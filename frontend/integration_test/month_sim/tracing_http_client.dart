import 'dart:collection';
import 'dart:convert';
import 'package:http/http.dart' as http;

class HttpTraceEntry {
  final String timestamp;
  final String method;
  final String url;
  final int statusCode;
  final int durationMs;
  final String? requestId;
  final String? requestBody;
  final String? responseBody;

  HttpTraceEntry({
    required this.timestamp,
    required this.method,
    required this.url,
    required this.statusCode,
    required this.durationMs,
    this.requestId,
    this.requestBody,
    this.responseBody,
  });

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp,
        'method': method,
        'url': url,
        'statusCode': statusCode,
        'durationMs': durationMs,
        if (requestId != null) 'requestId': requestId,
        if (requestBody != null) 'requestBody': requestBody,
        if (responseBody != null) 'responseBody': responseBody,
      };
}

/// HTTP client wrapper with a 50-entry circular trace buffer, recursive secret
/// redaction, and strict 5xx / unexpected-4xx trapping for E2E diagnostics.
class TracingHttpClient extends http.BaseClient {
  final http.Client _inner;
  final int maxEntries;
  final Queue<HttpTraceEntry> _buffer = Queue<HttpTraceEntry>();
  final List<HttpTraceEntry> _trapped5xx = [];
  final List<HttpTraceEntry> _trapped4xx = [];
  final List<Set<int>> _allowedStack = [];

  static const _secretKeyFragments = [
    'authorization',
    'cookie',
    'password',
    'token',
    'refreshtoken',
    'totpsecret',
    'secret',
    'pin',
  ];

  TracingHttpClient(this._inner, {this.maxEntries = 50});

  List<HttpTraceEntry> get entries => List.unmodifiable(_buffer);
  List<HttpTraceEntry> get trapped5xx => List.unmodifiable(_trapped5xx);
  List<HttpTraceEntry> get trapped4xx => List.unmodifiable(_trapped4xx);

  void clearTraps() {
    _trapped5xx.clear();
    _trapped4xx.clear();
  }

  void clearAll() {
    _buffer.clear();
    clearTraps();
  }

  Future<T> expectStatus<T>(int expectedStatus, Future<T> Function() fn) =>
      allowStatuses([expectedStatus], fn);

  Future<T> allowStatuses<T>(List<int> allowedStatuses, Future<T> Function() fn) async {
    _allowedStack.add(allowedStatuses.toSet());
    try {
      return await fn();
    } finally {
      _allowedStack.removeLast();
    }
  }

  bool _isAllowed(int statusCode) {
    for (final set in _allowedStack) {
      if (set.contains(statusCode)) return true;
    }
    return false;
  }

  static bool _isSecretKey(String key) {
    final lower = key.toLowerCase();
    for (final frag in _secretKeyFragments) {
      if (lower.contains(frag)) return true;
    }
    return false;
  }

  static dynamic redactValue(dynamic val) {
    if (val is Map) {
      final out = <String, dynamic>{};
      val.forEach((k, v) {
        final keyStr = k.toString();
        out[keyStr] = _isSecretKey(keyStr) ? '[REDACTED]' : redactValue(v);
      });
      return out;
    }
    if (val is List) {
      return val.map(redactValue).toList();
    }
    return val;
  }

  static String? redactAndTruncateBody(String? raw, {int maxChars = 4096}) {
    if (raw == null || raw.isEmpty) return null;
    String processed = raw;
    try {
      final decoded = jsonDecode(raw);
      processed = jsonEncode(redactValue(decoded));
    } catch (_) {
      // Non-JSON text: mask Bearer tokens if present
      processed = raw.replaceAll(RegExp(r'Bearer\s+[A-Za-z0-9\-_\.]+', caseSensitive: false), 'Bearer [REDACTED]');
    }
    if (processed.length > maxChars) {
      return '${processed.substring(0, maxChars)}...[truncated]';
    }
    return processed;
  }

  void _record(HttpTraceEntry entry) {
    if (_buffer.length >= maxEntries) {
      _buffer.removeFirst();
    }
    _buffer.addLast(entry);
    if (entry.statusCode >= 500) {
      _trapped5xx.add(entry);
    } else if (entry.statusCode >= 400 && !_isAllowed(entry.statusCode)) {
      _trapped4xx.add(entry);
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final sw = Stopwatch()..start();
    String? reqBody;
    if (request is http.Request) {
      reqBody = redactAndTruncateBody(request.body);
    }
    final streamed = await _inner.send(request);
    final bytes = await streamed.stream.toBytes();
    sw.stop();

    final respText = utf8.decode(bytes, allowMalformed: true);
    final reqId = streamed.headers['x-request-id'] ?? request.headers['x-request-id'];
    _record(
      HttpTraceEntry(
        timestamp: DateTime.now().toUtc().toIso8601String(),
        method: request.method,
        url: request.url.toString(),
        statusCode: streamed.statusCode,
        durationMs: sw.elapsedMilliseconds,
        requestId: reqId,
        requestBody: reqBody,
        responseBody: redactAndTruncateBody(respText),
      ),
    );

    return http.StreamedResponse(
      Stream.value(bytes),
      streamed.statusCode,
      contentLength: bytes.length,
      request: streamed.request,
      headers: streamed.headers,
      isRedirect: streamed.isRedirect,
      persistentConnection: streamed.persistentConnection,
      reasonPhrase: streamed.reasonPhrase,
    );
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
