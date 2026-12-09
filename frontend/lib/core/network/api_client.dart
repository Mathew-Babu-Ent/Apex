import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';

/// Base exception thrown on non-2xx HTTP responses or network failures.
class ApiException implements Exception {
  final int statusCode;
  final String code;
  final String message;
  final Map<String, dynamic>? details;

  ApiException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  @override
  String toString() => message;
}

/// Raised when Fastify enforces HTTP 426 Upgrade Required after the 3-day grace deadline.
class ClientUpdateRequiredException extends ApiException {
  ClientUpdateRequiredException({
    required super.message,
    super.details,
  }) : super(
          statusCode: 426,
          code: 'CLIENT_UPDATE_REQUIRED',
        );
}

/// Shared HTTP transport for all Apex repositories and authentication flows.
/// Injects bearer JWTs, client SemVer, and platform metadata on every request.
class ApiClient {
  /// Global count of in-flight HTTP requests so the UI can show a subtle
  /// bottom-right activity pill whenever Apex is talking to the server.
  static final ValueNotifier<int> activeRequestsCount = ValueNotifier<int>(0);

  String _baseUrl;
  String? _token;
  String _appVersion;
  final http.Client _http;
  void Function(ClientUpdateRequiredException error)? onUpdateRequired;
  void Function(String message)? onUnauthorized;

  ApiClient({
    String? baseUrl,
    String? appVersion,
    http.Client? httpClient,
    this.onUpdateRequired,
    this.onUnauthorized,
  })  : _baseUrl = _normalizeBaseUrl(baseUrl ?? AppConfig.apiBaseUrl),
        _appVersion = appVersion ?? AppConfig.defaultAppVersion,
        _http = httpClient ?? http.Client();

  String get baseUrl => _baseUrl;
  String get appVersion => _appVersion;
  bool get hasToken => _token != null && _token!.isNotEmpty;

  void updateBaseUrl(String url) {
    final normalized = _normalizeBaseUrl(url);
    if (normalized.isNotEmpty) {
      _baseUrl = normalized;
    }
  }

  void updateToken(String? token) {
    _token = (token != null && token.trim().isNotEmpty) ? token.trim() : null;
  }

  void updateAppVersion(String version) {
    if (version.trim().isNotEmpty) {
      _appVersion = version.trim();
    }
  }

  static String _normalizeBaseUrl(String raw) {
    return raw.trim().replaceAll(RegExp(r'/+$'), '');
  }

  Map<String, String> _headers({
    bool authenticated = true,
    bool includeJsonContentType = true,
  }) {
    final map = <String, String>{
      if (includeJsonContentType) 'Content-Type': 'application/json',
      'X-Apex-Client-Version': _appVersion,
      'X-Apex-Platform': AppConfig.platformName,
    };
    if (authenticated && _token != null && _token!.isNotEmpty) {
      map['Authorization'] = 'Bearer $_token';
    }
    return map;
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$_baseUrl$cleanPath').replace(
      queryParameters: query != null && query.isNotEmpty ? query : null,
    );
  }

  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
    bool authenticated = true,
  }) async {
    final response = await _send(
      () => _http.get(
        _uri(path, query),
        headers: _headers(authenticated: authenticated, includeJsonContentType: false),
      ),
    );
    return _decodeObject(response);
  }

  Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body, {
    bool authenticated = true,
    Map<String, String>? extraHeaders,
  }) async {
    final headers = _headers(authenticated: authenticated);
    if (extraHeaders != null) headers.addAll(extraHeaders);
    final response = await _send(
      () => _http.post(_uri(path), headers: headers, body: jsonEncode(body)),
    );
    return _decodeObject(response);
  }

  Future<Map<String, dynamic>> putJson(
    String path,
    Map<String, dynamic> body, {
    bool authenticated = true,
  }) async {
    final response = await _send(
      () => _http.put(
        _uri(path),
        headers: _headers(authenticated: authenticated),
        body: jsonEncode(body),
      ),
    );
    return _decodeObject(response);
  }

  Future<Map<String, dynamic>> patchJson(
    String path,
    Map<String, dynamic> body, {
    bool authenticated = true,
  }) async {
    final response = await _send(
      () => _http.patch(
        _uri(path),
        headers: _headers(authenticated: authenticated),
        body: jsonEncode(body),
      ),
    );
    return _decodeObject(response);
  }

  Future<Map<String, dynamic>> deleteJson(
    String path, {
    bool authenticated = true,
  }) async {
    final response = await _send(
      () => _http.delete(
        _uri(path),
        headers: _headers(authenticated: authenticated, includeJsonContentType: false),
      ),
    );
    return _decodeObject(response);
  }

  Future<Uint8List> downloadBytes(String url) async {
    final parsed = Uri.parse(url);
    final response = await _http.get(parsed).timeout(const Duration(seconds: 60));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        statusCode: response.statusCode,
        code: 'DOWNLOAD_FAILED',
        message: 'Installer download failed (HTTP ${response.statusCode}).',
      );
    }
    return response.bodyBytes;
  }

  Future<http.Response> _send(Future<http.Response> Function() requestFn) async {
    Future.microtask(() => activeRequestsCount.value++);
    try {
      return await requestFn().timeout(const Duration(seconds: 60));
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(
        statusCode: 0,
        code: 'NETWORK_ERROR',
        message: 'Unable to reach Apex server at $_baseUrl. Check your server URL or connection.',
      );
    } finally {
      Future.microtask(() {
        activeRequestsCount.value = (activeRequestsCount.value - 1).clamp(0, 999999);
      });
    }
  }

  Map<String, dynamic> _decodeObject(http.Response response) {
    Map<String, dynamic> payload = <String, dynamic>{};
    if (response.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          payload = decoded;
        } else {
          payload = {'data': decoded};
        }
      } catch (e) {
        debugPrint('Non-JSON API response: $e');
      }
    }

    if (response.statusCode == 426) {
      final err = ClientUpdateRequiredException(
        message: payload['message']?.toString() ??
            'A critical update is required before continuing.',
        details: payload['details'] is Map<String, dynamic>
            ? payload['details'] as Map<String, dynamic>
            : null,
      );
      onUpdateRequired?.call(err);
      throw err;
    }

    if (response.statusCode == 401) {
      final msg = payload['message']?.toString() ?? 'Session expired or invalid authentication token.';
      onUnauthorized?.call(msg);
      throw ApiException(
        statusCode: 401,
        code: 'UNAUTHORIZED',
        message: msg,
        details: payload['details'] is Map<String, dynamic>
            ? payload['details'] as Map<String, dynamic>
            : null,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        statusCode: response.statusCode,
        code: payload['code']?.toString() ?? 'API_ERROR',
        message: payload['message']?.toString() ??
            'Request failed with status ${response.statusCode}.',
        details: payload['details'] is Map<String, dynamic>
            ? payload['details'] as Map<String, dynamic>
            : null,
      );
    }

    return payload;
  }
}
