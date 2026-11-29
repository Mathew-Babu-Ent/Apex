import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Persistence contract for JWT tokens, session metadata, and verified update policy cache.
/// Abstracted so widget/unit tests use [MemoryTokenStore] cleanly without platform channels.
abstract class TokenStore {
  Future<void> saveToken(String? token);
  Future<String?> readToken();

  Future<void> saveBaseUrl(String? url);
  Future<String?> readBaseUrl();

  Future<void> saveSessionJson(String? json);
  Future<String?> readSessionJson();

  Future<void> saveUpdateCacheJson(String? json);
  Future<String?> readUpdateCacheJson();

  Future<void> saveReceiptsFolder(String? path);
  Future<String?> readReceiptsFolder();

  Future<void> saveRegisterPrefix(String? prefix);
  Future<String?> readRegisterPrefix();

  Future<void> saveOfflinePin(String? pin);
  Future<String?> readOfflinePin();

  Future<void> savePrinterType(String? type);
  Future<String?> readPrinterType();

  Future<void> saveAutoKickDrawer(bool kick);
  Future<bool> readAutoKickDrawer();

  Future<void> saveSelectedPrinter(String? name);
  Future<String?> readSelectedPrinter();

  Future<void> saveAutoPrintOnCheckout(bool autoPrint);
  Future<bool> readAutoPrintOnCheckout();

  Future<void> saveOnboardingDismissed(bool dismissed);
  Future<bool> readOnboardingDismissed();

  Future<void> saveOnboardingCompleted(bool completed);
  Future<bool> readOnboardingCompleted();

  Future<void> saveOnboardingManualSteps(List<String> steps);
  Future<List<String>> readOnboardingManualSteps();

  Future<void> saveSyncIntervalMinutes(int minutes);
  Future<int> readSyncIntervalMinutes();

  Future<void> clearAuth();
}

/// OS-encrypted credential storage via `flutter_secure_storage`
/// (Windows Credential Manager / DPAPI, macOS Keychain).
class SecureTokenStore implements TokenStore {
  static const _kToken = 'apex_jwt_token';
  static const _kBaseUrl = 'apex_api_base_url';
  static const _kSession = 'apex_session_json';
  static const _kUpdateCache = 'apex_update_policy_cache';
  static const _kReceiptsFolder = 'apex_receipts_folder';
  static const _kRegisterPrefix = 'apex_register_prefix';
  static const _kOfflinePin = 'apex_offline_pin';
  static const _kPrinterType = 'apex_printer_type';
  static const _kAutoKickDrawer = 'apex_auto_kick_drawer';
  static const _kSelectedPrinter = 'apex_selected_printer';
  static const _kAutoPrintCheckout = 'apex_auto_print_checkout';
  static const _kOnboardingDismissed = 'apex_onboarding_dismissed';
  static const _kOnboardingCompleted = 'apex_onboarding_completed';
  static const _kOnboardingManualSteps = 'apex_onboarding_manual_steps';
  static const _kSyncIntervalMinutes = 'apex_sync_interval_minutes';

  final FlutterSecureStorage _storage;

  SecureTokenStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<void> saveToken(String? token) async {
    if (token == null || token.isEmpty) {
      await _storage.delete(key: _kToken);
    } else {
      await _storage.write(key: _kToken, value: token);
    }
  }

  @override
  Future<String?> readToken() => _storage.read(key: _kToken);

  @override
  Future<void> saveBaseUrl(String? url) async {
    if (url == null || url.isEmpty) {
      await _storage.delete(key: _kBaseUrl);
    } else {
      await _storage.write(key: _kBaseUrl, value: url);
    }
  }

  @override
  Future<String?> readBaseUrl() => _storage.read(key: _kBaseUrl);

  @override
  Future<void> saveSessionJson(String? json) async {
    if (json == null || json.isEmpty) {
      await _storage.delete(key: _kSession);
    } else {
      await _storage.write(key: _kSession, value: json);
    }
  }

  @override
  Future<String?> readSessionJson() => _storage.read(key: _kSession);

  @override
  Future<void> saveUpdateCacheJson(String? json) async {
    if (json == null || json.isEmpty) {
      await _storage.delete(key: _kUpdateCache);
    } else {
      await _storage.write(key: _kUpdateCache, value: json);
    }
  }

  @override
  Future<String?> readUpdateCacheJson() => _storage.read(key: _kUpdateCache);

  @override
  Future<void> saveReceiptsFolder(String? path) async {
    if (path == null || path.isEmpty) {
      await _storage.delete(key: _kReceiptsFolder);
    } else {
      await _storage.write(key: _kReceiptsFolder, value: path);
    }
  }

  @override
  Future<String?> readReceiptsFolder() => _storage.read(key: _kReceiptsFolder);

  @override
  Future<void> saveRegisterPrefix(String? prefix) async {
    if (prefix == null || prefix.isEmpty) {
      await _storage.delete(key: _kRegisterPrefix);
    } else {
      await _storage.write(key: _kRegisterPrefix, value: prefix);
    }
  }

  @override
  Future<String?> readRegisterPrefix() => _storage.read(key: _kRegisterPrefix);

  @override
  Future<void> saveOfflinePin(String? pin) async {
    if (pin == null || pin.isEmpty) {
      await _storage.delete(key: _kOfflinePin);
    } else {
      await _storage.write(key: _kOfflinePin, value: pin);
    }
  }

  @override
  Future<String?> readOfflinePin() => _storage.read(key: _kOfflinePin);

  @override
  Future<void> savePrinterType(String? type) async {
    if (type == null || type.isEmpty) {
      await _storage.delete(key: _kPrinterType);
    } else {
      await _storage.write(key: _kPrinterType, value: type);
    }
  }

  @override
  Future<String?> readPrinterType() => _storage.read(key: _kPrinterType);

  @override
  Future<void> saveAutoKickDrawer(bool kick) async {
    await _storage.write(key: _kAutoKickDrawer, value: kick ? 'true' : 'false');
  }

  @override
  Future<bool> readAutoKickDrawer() async {
    final val = await _storage.read(key: _kAutoKickDrawer);
    return val != 'false';
  }

  @override
  Future<void> saveSelectedPrinter(String? name) async {
    if (name == null || name.isEmpty) {
      await _storage.delete(key: _kSelectedPrinter);
    } else {
      await _storage.write(key: _kSelectedPrinter, value: name);
    }
  }

  @override
  Future<String?> readSelectedPrinter() => _storage.read(key: _kSelectedPrinter);

  @override
  Future<void> saveAutoPrintOnCheckout(bool autoPrint) async {
    await _storage.write(key: _kAutoPrintCheckout, value: autoPrint ? 'true' : 'false');
  }

  @override
  Future<bool> readAutoPrintOnCheckout() async {
    final val = await _storage.read(key: _kAutoPrintCheckout);
    return val != 'false';
  }

  @override
  Future<void> saveOnboardingDismissed(bool dismissed) async {
    await _storage.write(key: _kOnboardingDismissed, value: dismissed ? 'true' : 'false');
  }

  @override
  Future<bool> readOnboardingDismissed() async {
    final val = await _storage.read(key: _kOnboardingDismissed);
    return val == 'true';
  }

  @override
  Future<void> saveOnboardingCompleted(bool completed) async {
    await _storage.write(key: _kOnboardingCompleted, value: completed ? 'true' : 'false');
  }

  @override
  Future<bool> readOnboardingCompleted() async {
    final val = await _storage.read(key: _kOnboardingCompleted);
    return val == 'true';
  }

  @override
  Future<void> saveOnboardingManualSteps(List<String> steps) async {
    await _storage.write(key: _kOnboardingManualSteps, value: jsonEncode(steps));
  }

  @override
  Future<List<String>> readOnboardingManualSteps() async {
    final val = await _storage.read(key: _kOnboardingManualSteps);
    if (val == null || val.isEmpty) return [];
    try {
      final decoded = jsonDecode(val);
      if (decoded is List) return decoded.map((e) => e.toString()).toList();
    } catch (_) {}
    return [];
  }

  @override
  Future<void> saveSyncIntervalMinutes(int minutes) async {
    await _storage.write(key: _kSyncIntervalMinutes, value: minutes.toString());
  }

  @override
  Future<int> readSyncIntervalMinutes() async {
    final val = await _storage.read(key: _kSyncIntervalMinutes);
    final parsed = int.tryParse(val ?? '');
    if (parsed != null && [0, 5, 10, 15, 30].contains(parsed)) {
      return parsed;
    }
    return 5;
  }

  @override
  Future<void> clearAuth() async {
    await _storage.delete(key: _kToken);
    await _storage.delete(key: _kSession);
  }
}

/// Ephemeral in-memory store used cleanly in unit and widget tests.
class MemoryTokenStore implements TokenStore {
  String? _token;
  String? _baseUrl;
  String? _session;
  String? _updateCache;
  String? _receiptsFolder;
  String? _registerPrefix;
  String? _offlinePin;
  String? _printerType;
  bool _autoKickDrawer = true;
  String? _selectedPrinter;
  bool _autoPrintOnCheckout = true;
  bool _onboardingDismissed = false;
  bool _onboardingCompleted = false;
  List<String> _onboardingManualSteps = [];
  int _syncIntervalMinutes = 5;

  @override
  Future<void> saveToken(String? token) async => _token = token;

  @override
  Future<String?> readToken() async => _token;

  @override
  Future<void> saveBaseUrl(String? url) async => _baseUrl = url;

  @override
  Future<String?> readBaseUrl() async => _baseUrl;

  @override
  Future<String?> readSessionJson() async => _session;

  @override
  Future<void> saveSessionJson(String? json) async => _session = json;

  @override
  Future<String?> readUpdateCacheJson() async => _updateCache;

  @override
  Future<void> saveUpdateCacheJson(String? json) async => _updateCache = json;

  @override
  Future<String?> readReceiptsFolder() async => _receiptsFolder;

  @override
  Future<void> saveReceiptsFolder(String? path) async => _receiptsFolder = path;

  @override
  Future<void> saveRegisterPrefix(String? prefix) async => _registerPrefix = prefix;

  @override
  Future<String?> readRegisterPrefix() async => _registerPrefix;

  @override
  Future<void> saveOfflinePin(String? pin) async => _offlinePin = pin;

  @override
  Future<String?> readOfflinePin() async => _offlinePin;

  @override
  Future<void> savePrinterType(String? type) async => _printerType = type;

  @override
  Future<String?> readPrinterType() async => _printerType;

  @override
  Future<void> saveAutoKickDrawer(bool kick) async => _autoKickDrawer = kick;

  @override
  Future<bool> readAutoKickDrawer() async => _autoKickDrawer;

  @override
  Future<void> saveSelectedPrinter(String? name) async => _selectedPrinter = name;

  @override
  Future<String?> readSelectedPrinter() async => _selectedPrinter;

  @override
  Future<void> saveAutoPrintOnCheckout(bool autoPrint) async => _autoPrintOnCheckout = autoPrint;

  @override
  Future<bool> readAutoPrintOnCheckout() async => _autoPrintOnCheckout;

  @override
  Future<void> saveOnboardingDismissed(bool dismissed) async => _onboardingDismissed = dismissed;

  @override
  Future<bool> readOnboardingDismissed() async => _onboardingDismissed;

  @override
  Future<void> saveOnboardingCompleted(bool completed) async => _onboardingCompleted = completed;

  @override
  Future<bool> readOnboardingCompleted() async => _onboardingCompleted;

  @override
  Future<void> saveOnboardingManualSteps(List<String> steps) async => _onboardingManualSteps = List.from(steps);

  @override
  Future<List<String>> readOnboardingManualSteps() async => List.from(_onboardingManualSteps);

  @override
  Future<void> saveSyncIntervalMinutes(int minutes) async => _syncIntervalMinutes = minutes;

  @override
  Future<int> readSyncIntervalMinutes() async => _syncIntervalMinutes;

  @override
  Future<void> clearAuth() async {
    _token = null;
    _session = null;
  }
}
