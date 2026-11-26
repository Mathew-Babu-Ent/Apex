import 'dart:async';
import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../config/platform_helper.dart';
import '../models/apex_models.dart';
import '../network/api_client.dart';
import 'token_store.dart';

/// Client-side enforcement of Apex Desktop release updates & the 3-Day Critical Lock policy.
///
/// Security properties:
/// - Ed25519 signature verification against pinned [publicKeyBase64] rejects spoofed manifests.
/// - Downloaded installers undergo byte-for-byte SHA-256 verification before launching.
/// - Server UTC + monotonic [Stopwatch] offset prevents bypassing Day 3 by rolling back local Windows clock.
/// - **Zero Mid-Shift Interruption**: Never locks during an active open POS shift; waits for natural boundaries
///   (app launch, sign-in, opening a new register shift).
class UpdateService extends ChangeNotifier {
  final ApiClient apiClient;
  final TokenStore tokenStore;
  final String publicKeyBase64;
  final Stopwatch _monotonicClock = Stopwatch();

  ReleaseManifestModel? _latestManifest;
  ReleaseManifestModel? _criticalManifest;
  DateTime? _verifiedServerUtcAnchor;
  DateTime? _criticalDeadlineUtc;
  bool _updateAvailable = false;
  bool _hasActiveShift = false;
  bool _serverForcedLock = false;
  bool _isChecking = false;
  bool _isDownloading = false;
  String? _statusMessage;
  String? _verifiedInstallerPath;

  UpdateService({
    required this.apiClient,
    required this.tokenStore,
    String? publicKeyOverride,
  }) : publicKeyBase64 = publicKeyOverride ?? AppConfig.releasePublicKeyBase64 {
    apiClient.onUpdateRequired = _handleServer426;
  }

  ReleaseManifestModel? get latestManifest => _latestManifest;
  ReleaseManifestModel? get activeManifest => _criticalManifest ?? _latestManifest;
  bool get updateAvailable => _updateAvailable;
  bool get hasActiveShift => _hasActiveShift;
  bool get isChecking => _isChecking;
  bool get isDownloading => _isDownloading;
  String? get statusMessage => _statusMessage;
  String? get verifiedInstallerPath => _verifiedInstallerPath;
  DateTime? get criticalDeadlineUtc => _criticalDeadlineUtc;

  /// Estimate current UTC using anchored server timestamp + local monotonic elapsed time.
  DateTime get estimatedServerUtc {
    if (_verifiedServerUtcAnchor != null && _monotonicClock.isRunning) {
      return _verifiedServerUtcAnchor!.add(_monotonicClock.elapsed);
    }
    return DateTime.now().toUtc();
  }

  Duration? get remainingGraceDuration {
    if (_criticalDeadlineUtc == null) return null;
    return _criticalDeadlineUtc!.difference(estimatedServerUtc);
  }

  /// True once the critical release is outdated and deadline expired.
  bool get isCriticalDeadlinePassed {
    if (_serverForcedLock) return true;
    final policy = _criticalManifest;
    final deadline = _criticalDeadlineUtc;
    if (policy == null || deadline == null) return false;
    final isBelowMin = compareSemver(apiClient.appVersion, policy.minRequiredVersion) < 0;
    return isBelowMin && !estimatedServerUtc.isBefore(deadline);
  }

  /// True when the user MUST be shown a countdown banner (Days 0-3 or Recommended update).
  bool get shouldShowUpdateBanner {
    if (_latestManifest == null) return false;
    if (_criticalManifest != null &&
        compareSemver(apiClient.appVersion, _criticalManifest!.minRequiredVersion) < 0) {
      return true;
    }
    return _updateAvailable &&
        (_latestManifest!.severity == 'RECOMMENDED' || _latestManifest!.severity == 'CRITICAL');
  }

  /// Enforces lock strictly at natural boundaries (Launch, Sign-In, Opening New Shift),
  /// OR after an HTTP 426 response, while NEVER locking mid-checkout on an open shift.
  bool get isLockedAtBoundary {
    if (_serverForcedLock && !_hasActiveShift) return true;
    return isCriticalDeadlinePassed && !_hasActiveShift;
  }

  /// Shown when Day-3 deadline just expired while a cashier already had a shift open.
  bool get hasPendingLockAfterShift => isCriticalDeadlinePassed && _hasActiveShift;

  void setActiveShiftState(bool isShiftOpen) {
    if (_hasActiveShift != isShiftOpen) {
      _hasActiveShift = isShiftOpen;
      notifyListeners();
    }
  }

  /// Load cached offline policy on startup before querying backend `/api/v1/releases/latest`.
  Future<void> initialize() async {
    final cached = await tokenStore.readUpdateCacheJson();
    if (cached != null && cached.isNotEmpty) {
      try {
        final map = jsonDecode(cached) as Map<String, dynamic>;
        final critMap = map['criticalPolicy'] as Map<String, dynamic>?;
        final serverAnchorStr = map['lastServerUtc']?.toString();
        if (critMap != null) {
          final parsed = ReleaseManifestModel.fromJson(critMap);
          final sigOk = await verifyManifestSignature(parsed);
          if (sigOk) {
            _criticalManifest = parsed;
            _criticalDeadlineUtc = parsed.lockAfterUtc != null
                ? DateTime.tryParse(parsed.lockAfterUtc!)?.toUtc()
                : null;
            if (serverAnchorStr != null) {
              final serverUtc = DateTime.tryParse(serverAnchorStr)?.toUtc();
              if (serverUtc != null) {
                // Use whichever is later to resist offline OS clock rewind tampering.
                final nowUtc = DateTime.now().toUtc();
                _verifiedServerUtcAnchor = nowUtc.isAfter(serverUtc) ? nowUtc : serverUtc;
                _monotonicClock.reset();
                _monotonicClock.start();
              }
            }
          }
        }
      } catch (_) {
        // Ignore corrupt local cache; server refresh will overwrite.
      }
    }
    // Do not block cold-start splash waiting for release metadata over the network.
    unawaited(checkForUpdates());
  }

  Future<void> checkForUpdates() async {
    _isChecking = true;
    notifyListeners();
    try {
      final res = await apiClient.getJson(
        '/api/v1/releases/latest',
        query: {
          'platform': AppConfig.platformName,
          'currentVersion': apiClient.appVersion,
        },
        authenticated: false,
      );

      final serverTimeStr = res['serverTimeUtc']?.toString();
      if (serverTimeStr != null) {
        final serverUtc = DateTime.tryParse(serverTimeStr)?.toUtc();
        if (serverUtc != null) {
          _verifiedServerUtcAnchor = serverUtc;
          _monotonicClock.reset();
          _monotonicClock.start();
        }
      }

      final relRaw = res['release'] as Map<String, dynamic>?;
      final critRaw = res['criticalPolicy'] as Map<String, dynamic>?;

      ReleaseManifestModel? verifiedLatest;
      if (relRaw != null) {
        final candidate = ReleaseManifestModel.fromJson(relRaw);
        if (await verifyManifestSignature(candidate)) {
          verifiedLatest = candidate;
        } else {
          _statusMessage = 'Release manifest failed Ed25519 signature verification.';
        }
      }

      ReleaseManifestModel? verifiedCrit;
      if (critRaw != null) {
        final critCandidate = ReleaseManifestModel.fromJson(critRaw);
        if (await verifyManifestSignature(critCandidate)) {
          verifiedCrit = critCandidate;
        }
      }

      _latestManifest = verifiedLatest;
      _criticalManifest = verifiedCrit;
      _updateAvailable = verifiedLatest != null &&
          compareSemver(apiClient.appVersion, verifiedLatest.version) < 0;
      _criticalDeadlineUtc = verifiedCrit?.lockAfterUtc != null
          ? DateTime.tryParse(verifiedCrit!.lockAfterUtc!)?.toUtc()
          : null;

      if (verifiedCrit != null) {
        await tokenStore.saveUpdateCacheJson(
          jsonEncode({
            'criticalPolicy': verifiedCrit.toJson(),
            'lastServerUtc': (_verifiedServerUtcAnchor ?? DateTime.now().toUtc()).toIso8601String(),
          }),
        );
      } else {
        await tokenStore.saveUpdateCacheJson(null);
      }

      if (res['mustUpdateNow'] == true && verifiedCrit != null) {
        _serverForcedLock = true;
      } else if (!_updateAvailable) {
        _serverForcedLock = false;
      }
    } catch (e) {
      // Offline mode continues using cached verified policy safely.
      _statusMessage = e is ApiException ? null : e.toString();
    } finally {
      _isChecking = false;
      notifyListeners();
    }
  }

  /// Verify Ed25519 signature over canonical release payload.
  /// Returns true ONLY when signature verifies cleanly against [publicKeyBase64]
  /// (or when unpinned in non-signed local dev with OPTIONAL severity & empty signature check).
  Future<bool> verifyManifestSignature(ReleaseManifestModel manifest) async {
    if (publicKeyBase64.trim().isEmpty) {
      // Fail closed for CRITICAL updates if no verifying key is embedded in production builds.
      return kDebugMode && manifest.severity != 'CRITICAL';
    }
    try {
      final rawPub = base64Decode(publicKeyBase64.trim());
      if (rawPub.length != 32) return false;
      final sigBytes = base64Decode(manifest.signature.trim());
      final publicKey = SimplePublicKey(rawPub, type: KeyPairType.ed25519);
      final algorithm = Ed25519();
      final payload = utf8.encode(manifest.toCanonicalPayload());
      return await algorithm.verify(
        payload,
        signature: Signature(sigBytes, publicKey: publicKey),
      );
    } catch (_) {
      return false;
    }
  }

  /// Downloads installer from verified HTTPS URL, checks SHA-256 byte-for-byte,
  /// and launches Windows installer cleanly when requested.
  Future<({bool success, String message})> downloadVerifyAndInstall({
    bool launchAfterVerify = true,
  }) async {
    final target = activeManifest;
    if (target == null) {
      return (success: false, message: 'No verified update package available.');
    }

    final uri = Uri.tryParse(target.downloadUrl);
    if (uri == null || (!uri.isScheme('https') && !(kDebugMode && uri.host == 'localhost'))) {
      return (success: false, message: 'Update download URL must use HTTPS.');
    }

    _isDownloading = true;
    _statusMessage = 'Downloading verified installer v${target.version}...';
    notifyListeners();

    try {
      final bytes = await apiClient.downloadBytes(target.downloadUrl);
      final digest = await Sha256().hash(bytes);
      final actualHex = digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toLowerCase();

      if (actualHex != target.sha256.toLowerCase()) {
        _statusMessage = 'SHA-256 verification failed! Package rejected.';
        return (
          success: false,
          message: 'Installer checksum mismatch (expected ${target.sha256}, got $actualHex).'
        );
      }

      if (!PlatformHelper.supportsSelfUpdateInstaller) {
        _statusMessage = 'Checksum verified (v${target.version}). Refresh or re-download for this OS.';
        return (
          success: true,
          message: 'Verified v${target.version} (SHA-256 OK). Download from ${target.downloadUrl}.'
        );
      }

      final path = await PlatformHelper.writeTempInstallerFile(
        'ApexSetup-${target.version}.exe',
        bytes,
      );
      _verifiedInstallerPath = path;
      _statusMessage = 'Verified v${target.version} ready to install.';

      if (launchAfterVerify) {
        await PlatformHelper.launchInstallerAndExit(path);
      }

      return (success: true, message: 'Verified installer saved at $path');
    } catch (e) {
      _statusMessage = 'Update download failed: $e';
      return (success: false, message: 'Update failed: $e');
    } finally {
      _isDownloading = false;
      notifyListeners();
    }
  }

  void _handleServer426(ClientUpdateRequiredException error) {
    _serverForcedLock = true;
    final details = error.details;
    if (details != null && _criticalManifest == null) {
      final dl = details['downloadUrl']?.toString() ?? '';
      final ver = details['latestVersion']?.toString() ?? '1.0.1';
      final minVer = details['minRequiredVersion']?.toString() ?? ver;
      final lockUtc = details['lockAfterUtc']?.toString();
      _criticalManifest = ReleaseManifestModel(
        platform: AppConfig.platformName,
        version: ver,
        minRequiredVersion: minVer,
        severity: 'CRITICAL',
        lockAfterUtc: lockUtc,
        downloadUrl: dl,
        sha256: '',
        signature: '',
        releaseNotes: details['releaseNotes']?.toString(),
      );
      if (lockUtc != null) {
        _criticalDeadlineUtc = DateTime.tryParse(lockUtc)?.toUtc();
      }
    }
    notifyListeners();
  }

  static int compareSemver(String a, String b) {
    List<int> parse(String v) => v
        .trim()
        .replaceFirst(RegExp(r'^v', caseSensitive: false), '')
        .split(RegExp(r'[+-]'))
        .first
        .split('.')
        .map((n) => int.tryParse(n) ?? 0)
        .toList();

    final pa = parse(a);
    final pb = parse(b);
    final maxLen = pa.length > pb.length ? pa.length : pb.length;
    final len = maxLen < 3 ? 3 : maxLen;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va < vb) return -1;
      if (va > vb) return 1;
    }
    return 0;
  }
}
