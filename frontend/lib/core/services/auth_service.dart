import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../models/apex_models.dart';
import '../network/api_client.dart';
import 'token_store.dart';

/// Manages real authenticated user sessions, TOTP MFA enrollment/verification,
/// company workspace selection, and server-issued RBAC permissions.
class AuthService extends ChangeNotifier {
  final ApiClient apiClient;
  final TokenStore tokenStore;

  AuthUserModel? _currentUser;
  CompanyModel? _currentCompany;
  List<String> _roles = [];
  Set<String> _permissions = {};
  List<CompanyOptionModel> _pendingCompanies = [];
  bool _isInitialized = false;
  String? sessionExpiredNotice;

  AuthService({
    required this.apiClient,
    required this.tokenStore,
  });

  bool get isInitialized => _isInitialized;
  bool get isAuthenticated => apiClient.hasToken && _currentUser != null && _currentCompany != null;
  AuthUserModel? get currentUser => _currentUser;
  CompanyModel? get currentCompany => _currentCompany;
  List<String> get roles => List.unmodifiable(_roles);
  Set<String> get permissions => Set.unmodifiable(_permissions);
  List<CompanyOptionModel> get pendingCompanies => List.unmodifiable(_pendingCompanies);

  String get currentUserInitials {
    final name = _currentUser?.fullName.trim() ?? 'US';
    final parts = name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return name.isNotEmpty ? name.substring(0, name.length >= 2 ? 2 : 1).toUpperCase() : 'US';
  }

  /// Restore persisted encrypted token and refresh `/auth/me` + `/auth/company` if available.
  Future<void> initialize() async {
    final savedUrl = await tokenStore.readBaseUrl();
    if (savedUrl != null && savedUrl.isNotEmpty) {
      apiClient.updateBaseUrl(savedUrl);
    }

    final savedToken = await tokenStore.readToken();
    final savedSession = await tokenStore.readSessionJson();

    if (savedToken != null && savedToken.isNotEmpty) {
      apiClient.updateToken(savedToken);
      var hasCachedSession = false;
      if (savedSession != null && savedSession.isNotEmpty) {
        try {
          _hydrateFromMap(jsonDecode(savedSession) as Map<String, dynamic>);
          hasCachedSession = _currentUser != null && _currentCompany != null;
        } catch (_) {
          await tokenStore.clearAuth();
        }
      }
      if (hasCachedSession) {
        // Non-blocking background token/profile refresh so cold start never stalls offline
        unawaited(_refreshSessionInBackground());
      } else {
        try {
          await refreshProfileAndCompany();
        } on ApiException catch (e) {
          if (e.statusCode == 401 || e.statusCode == 403) {
            await logout();
          }
        }
      }
    }

    _isInitialized = true;
    notifyListeners();
  }

  Future<void> _refreshSessionInBackground() async {
    try {
      await refreshProfileAndCompany();
      // Silently renew JWT so long-running desktop sessions stay valid without unexpected 401 expirations.
      try {
        final refreshed = await apiClient.postJson('/api/v1/auth/refresh', {});
        final newToken = refreshed['token']?.toString();
        if (newToken != null && newToken.isNotEmpty) {
          apiClient.updateToken(newToken);
          await tokenStore.saveToken(newToken);
        }
      } catch (_) {}
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403) {
        await logout();
      }
    } catch (_) {
      // Transient offline / timeout error — keep cached local session active
    }
  }

  Future<void> setBackendUrl(String url) async {
    apiClient.updateBaseUrl(url);
    await tokenStore.saveBaseUrl(apiClient.baseUrl);
    notifyListeners();
  }

  /// Authenticate via `POST /api/v1/auth/login`.
  /// Returns `requiresCompanySelection: true` when user belongs to multiple workspaces.
  Future<({bool success, bool requiresCompanySelection, String? error})> login({
    required String email,
    required String password,
    String? companyId,
    String? totpCode,
  }) async {
    try {
      final res = await apiClient.postJson(
        '/api/v1/auth/login',
        {
          'email': email.trim(),
          'password': password,
          if (companyId != null && companyId.isNotEmpty) 'companyId': companyId,
          if (totpCode != null && totpCode.trim().isNotEmpty) 'totpCode': totpCode.trim(),
        },
        authenticated: false,
      );

      if (res['requiresCompanySelection'] == true) {
        final rawList = (res['companies'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(CompanyOptionModel.fromJson)
            .toList();
        _pendingCompanies = rawList;
        notifyListeners();
        return (success: false, requiresCompanySelection: true, error: null);
      }

      _pendingCompanies = [];
      sessionExpiredNotice = null;
      final token = res['token']?.toString() ?? '';
      if (token.isEmpty) {
        return (success: false, requiresCompanySelection: false, error: 'Missing JWT token in login response.');
      }

      apiClient.updateToken(token);
      await tokenStore.saveToken(token);
      _hydrateFromMap(res);
      await tokenStore.saveSessionJson(jsonEncode(res));

      // Fetch rich company details (legalName, CR, email, phone, address)
      await refreshCompanyOnly();
      notifyListeners();
      return (success: true, requiresCompanySelection: false, error: null);
    } on ApiException catch (e) {
      return (success: false, requiresCompanySelection: false, error: e.message);
    }
  }

  /// Register a new Bahrain tenant company and bootstrap Owner session.
  Future<({bool success, String? error})> registerCompany({
    required String companyName,
    required String ownerFullName,
    required String ownerEmail,
    required String ownerPassword,
    String? legalName,
    String? crNumber,
    String? vatNumber,
    String? address,
    String? ownerPhone,
  }) async {
    try {
      final res = await apiClient.postJson(
        '/api/v1/auth/register-company',
        {
          'companyName': companyName.trim(),
          'ownerFullName': ownerFullName.trim(),
          'ownerEmail': ownerEmail.trim(),
          'ownerPassword': ownerPassword,
          if (legalName != null && legalName.trim().isNotEmpty) 'legalName': legalName.trim(),
          if (crNumber != null && crNumber.trim().isNotEmpty) 'crNumber': crNumber.trim(),
          if (vatNumber != null && vatNumber.trim().isNotEmpty) 'vatNumber': vatNumber.trim(),
          if (address != null && address.trim().isNotEmpty) 'address': address.trim(),
          if (ownerPhone != null && ownerPhone.trim().isNotEmpty) 'ownerPhone': ownerPhone.trim(),
        },
        authenticated: false,
      );

      final token = res['token']?.toString() ?? '';
      if (token.isEmpty) {
        // Fallback login with same credentials if registration omitted token
        final loginRes = await login(email: ownerEmail, password: ownerPassword);
        return (success: loginRes.success, error: loginRes.error);
      }

      apiClient.updateToken(token);
      await tokenStore.saveToken(token);
      _hydrateFromMap(res);
      await _persistSessionSnapshot();
      try {
        await refreshProfileAndCompany();
      } catch (_) {}
      notifyListeners();
      return (success: true, error: null);
    } on ApiException catch (e) {
      return (success: false, error: e.message);
    }
  }

  /// Accept a team invitation token (`POST /api/v1/members/accept-invite`).
  Future<({bool success, String? error})> acceptInvite({
    required String token,
    required String fullName,
    required String password,
    String? phone,
  }) async {
    try {
      await apiClient.postJson(
        '/api/v1/members/accept-invite',
        {
          'token': token.trim(),
          'fullName': fullName.trim(),
          'password': password,
          if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
        },
        authenticated: false,
      );
      return (success: true, error: null);
    } on ApiException catch (e) {
      return (success: false, error: e.message);
    }
  }

  Future<void> refreshProfileAndCompany() async {
    if (!apiClient.hasToken) return;
    final meRes = await apiClient.getJson('/api/v1/auth/me');
    if (meRes['user'] is Map<String, dynamic>) {
      _currentUser = AuthUserModel.fromJson(meRes['user'] as Map<String, dynamic>);
    }
    if (meRes['roles'] is List) {
      _roles = (meRes['roles'] as List).map((e) => e.toString()).toList();
    }
    if (meRes['permissions'] is List) {
      _permissions = (meRes['permissions'] as List).map((e) => e.toString()).toSet();
    }
    await refreshCompanyOnly();
    await _persistSessionSnapshot();
    notifyListeners();
  }

  Future<void> refreshCompanyOnly() async {
    try {
      final compRes = await apiClient.getJson('/api/v1/auth/company');
      if (compRes['company'] is Map<String, dynamic>) {
        _currentCompany = CompanyModel.fromJson(compRes['company'] as Map<String, dynamic>);
      }
    } catch (_) {
      // Keep fallback company summary from login payload if company read permission is restricted.
    }
  }

  Future<({bool success, String? error})> updateProfile({
    String? fullName,
    String? phone,
  }) async {
    try {
      final res = await apiClient.patchJson('/api/v1/auth/me', {
        if (fullName != null && fullName.trim().isNotEmpty) 'fullName': fullName.trim(),
        if (phone != null) 'phone': phone.trim(),
      });
      if (res['user'] is Map<String, dynamic>) {
        _currentUser = AuthUserModel.fromJson(res['user'] as Map<String, dynamic>);
        await _persistSessionSnapshot();
        notifyListeners();
      }
      return (success: true, error: null);
    } on ApiException catch (e) {
      return (success: false, error: e.message);
    }
  }

  Future<({bool success, String? error})> updateCompanySettings({
    String? name,
    String? legalName,
    String? crNumber,
    String? vatNumber,
    String? address,
    String? skuPrefix,
    int? fiscalYearStartMonth,
    int? fiscalYearStartDay,
    Map<String, dynamic>? invoiceSettings,
  }) async {
    try {
      final res = await apiClient.patchJson('/api/v1/auth/company', {
        if (name != null) 'name': name.trim(),
        if (legalName != null) 'legalName': legalName.trim(),
        if (crNumber != null) 'crNumber': crNumber.trim(),
        if (vatNumber != null) 'vatNumber': vatNumber.trim(),
        if (address != null) 'address': address.trim(),
        if (skuPrefix != null && skuPrefix.trim().isNotEmpty)
          'skuPrefix': skuPrefix.trim().toUpperCase(),
        if (fiscalYearStartMonth != null) 'fiscalYearStartMonth': fiscalYearStartMonth,
        if (fiscalYearStartDay != null) 'fiscalYearStartDay': fiscalYearStartDay,
        if (invoiceSettings != null) 'invoiceSettings': invoiceSettings,
      });
      if (res['company'] is Map<String, dynamic>) {
        _currentCompany = CompanyModel.fromJson(res['company'] as Map<String, dynamic>);
        await _persistSessionSnapshot();
        notifyListeners();
      }
      return (success: true, error: null);
    } on ApiException catch (e) {
      return (success: false, error: e.message);
    }
  }

  Future<({bool success, String? secret, String? qrCodeUrl, String? error})> setupMfa({
    String? currentTotpCode,
  }) async {
    try {
      final res = await apiClient.postJson('/api/v1/auth/mfa/setup', {
        if (currentTotpCode != null && currentTotpCode.trim().isNotEmpty)
          'currentTotpCode': currentTotpCode.trim(),
      });
      return (
        success: true,
        secret: res['secret']?.toString(),
        qrCodeUrl: res['qrCodeUrl']?.toString(),
        error: null,
      );
    } on ApiException catch (e) {
      return (success: false, secret: null, qrCodeUrl: null, error: e.message);
    }
  }

  Future<({bool success, String? error})> verifyMfa(String token) async {
    try {
      await apiClient.postJson('/api/v1/auth/mfa/verify', {'token': token.trim()});
      if (_currentUser != null) {
        _currentUser = AuthUserModel(
          id: _currentUser!.id,
          email: _currentUser!.email,
          fullName: _currentUser!.fullName,
          isMfaEnabled: true,
        );
        await _persistSessionSnapshot();
        notifyListeners();
      }
      return (success: true, error: null);
    } on ApiException catch (e) {
      return (success: false, error: e.message);
    }
  }

  Future<void> logout() async {
    apiClient.updateToken(null);
    _currentUser = null;
    _currentCompany = null;
    _roles = [];
    _permissions = {};
    _pendingCompanies = [];
    sessionExpiredNotice = null;
    await tokenStore.clearAuth();
    notifyListeners();
  }

  /// Triggered immediately when Fastify returns HTTP 401 Unauthorized (STRIDE: Spoofing).
  /// Tears down expired in-memory state cleanly so the app never runs in an invalid zombie session.
  void handleSessionExpired([String? message]) {
    if (!isAuthenticated && !apiClient.hasToken) return;
    apiClient.updateToken(null);
    _currentUser = null;
    _currentCompany = null;
    _roles = [];
    _permissions = {};
    _pendingCompanies = [];
    sessionExpiredNotice = message ?? 'Your session has expired. Please sign in to reconnect.';
    tokenStore.clearAuth();
    notifyListeners();
  }

  bool hasPermission(String permissionKey) {
    if (_roles.contains('Owner')) return true;
    return _permissions.contains(permissionKey);
  }

  bool hasAnyPermission(Iterable<String> keys) {
    if (_roles.contains('Owner')) return true;
    return keys.any(_permissions.contains);
  }

  void _hydrateFromMap(Map<String, dynamic> map) {
    if (map['user'] is Map<String, dynamic>) {
      _currentUser = AuthUserModel.fromJson(map['user'] as Map<String, dynamic>);
    }
    if (map['company'] is Map<String, dynamic>) {
      _currentCompany = CompanyModel.fromJson(map['company'] as Map<String, dynamic>);
    }
    if (map['roles'] is List) {
      _roles = (map['roles'] as List).map((e) => e.toString()).toList();
    }
    if (map['permissions'] is List) {
      _permissions = (map['permissions'] as List).map((e) => e.toString()).toSet();
    }
  }

  Future<Map<String, dynamic>> acceptTerms() async {
    final version = AppConfig.defaultAppVersion;
    final res = await apiClient.postJson('/api/v1/legal/terms/accept', {'version': version});
    if (res['success'] == true) {
      if (_currentUser != null) {
        _currentUser = AuthUserModel(
          id: _currentUser!.id,
          email: _currentUser!.email,
          fullName: _currentUser!.fullName,
          isMfaEnabled: _currentUser!.isMfaEnabled,
          tosAcceptedVersion: version,
        );
        await _persistSessionSnapshot();
      }
      notifyListeners();
    }
    return res;
  }

  Future<void> _persistSessionSnapshot() async {
    if (_currentUser == null || _currentCompany == null) return;
    await tokenStore.saveSessionJson(
      jsonEncode({
        'user': _currentUser!.toJson(),
        'company': _currentCompany!.toJson(),
        'roles': _roles,
        'permissions': _permissions.toList(),
      }),
    );
  }
}
