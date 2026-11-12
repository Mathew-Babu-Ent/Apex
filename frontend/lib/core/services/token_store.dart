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
  Future<void> clearAuth() async {
    _token = null;
    _session = null;
  }
}
