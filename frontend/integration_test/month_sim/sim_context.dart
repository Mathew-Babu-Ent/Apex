import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'tracing_http_client.dart';

/// Shared state, authenticated HTTP helpers, RFC 6238 TOTP generator,
/// and UI/math assertion utilities for the 30-day Full-Company E2E suite.
class MonthSimContext {
  MonthSimContext({
    required this.apiUrl,
    required this.ownerEmail,
    required this.ownerPassword,
    this.heavyVolume = false,
  });

  final String apiUrl;
  final String ownerEmail;
  final String ownerPassword;
  final bool heavyVolume;

  String ownerToken = '';
  String ownerUserId = '';
  String companyId = '';
  String adminToken = '';
  String lastTokenRefreshUtc = '';

  late final TracingHttpClient tracer = TracingHttpClient(IOClient());

  final Map<String, String> accountsByCode = {};
  final List<String> productIds = [];
  final Map<String, Map<String, dynamic>> productsBySku = {};
  final List<String> categoryIds = [];
  final List<String> supplierIds = [];
  final List<String> customerIds = [];
  final List<String> expenseCategoryIds = [];
  final List<String> invoiceIds = [];
  final List<String> billIds = [];

  Map<String, dynamic> toJson() => {
        'apiUrl': apiUrl,
        'ownerEmail': ownerEmail,
        'ownerPassword': ownerPassword,
        'heavyVolume': heavyVolume,
        'ownerToken': ownerToken,
        'ownerUserId': ownerUserId,
        'companyId': companyId,
        'adminToken': adminToken,
        'lastTokenRefreshUtc': lastTokenRefreshUtc,
        'accountsByCode': accountsByCode,
        'productIds': productIds,
        'productsBySku': productsBySku,
        'categoryIds': categoryIds,
        'supplierIds': supplierIds,
        'customerIds': customerIds,
        'expenseCategoryIds': expenseCategoryIds,
        'invoiceIds': invoiceIds,
        'billIds': billIds,
      };

  static MonthSimContext fromJson(Map<String, dynamic> json) {
    final ctx = MonthSimContext(
      apiUrl: json['apiUrl']?.toString() ?? '',
      ownerEmail: json['ownerEmail']?.toString() ?? '',
      ownerPassword: json['ownerPassword']?.toString() ?? '',
      heavyVolume: json['heavyVolume'] == true,
    )
      ..ownerToken = json['ownerToken']?.toString() ?? ''
      ..ownerUserId = json['ownerUserId']?.toString() ?? ''
      ..companyId = json['companyId']?.toString() ?? ''
      ..adminToken = json['adminToken']?.toString() ?? ''
      ..lastTokenRefreshUtc = json['lastTokenRefreshUtc']?.toString() ?? '';

    final rawAccounts = json['accountsByCode'];
    if (rawAccounts is Map) {
      rawAccounts.forEach((k, v) {
        ctx.accountsByCode[k.toString()] = v.toString();
      });
    }
    void copyList(String key, List<String> dest) {
      final raw = json[key];
      if (raw is List) {
        dest.addAll(raw.map((e) => e.toString()));
      }
    }

    copyList('productIds', ctx.productIds);
    copyList('categoryIds', ctx.categoryIds);
    copyList('supplierIds', ctx.supplierIds);
    copyList('customerIds', ctx.customerIds);
    copyList('expenseCategoryIds', ctx.expenseCategoryIds);
    copyList('invoiceIds', ctx.invoiceIds);
    copyList('billIds', ctx.billIds);

    final rawProducts = json['productsBySku'];
    if (rawProducts is Map) {
      rawProducts.forEach((k, v) {
        if (v is Map) {
          ctx.productsBySku[k.toString()] = Map<String, dynamic>.from(v);
        }
      });
    }
    return ctx;
  }

  /// Hydrates this context instance in-place from a checkpoint map.
  void hydrateFrom(Map<String, dynamic> json) {
    final loaded = MonthSimContext.fromJson(json);
    ownerToken = loaded.ownerToken;
    ownerUserId = loaded.ownerUserId;
    companyId = loaded.companyId;
    adminToken = loaded.adminToken;
    lastTokenRefreshUtc = loaded.lastTokenRefreshUtc;
    accountsByCode
      ..clear()
      ..addAll(loaded.accountsByCode);
    productIds
      ..clear()
      ..addAll(loaded.productIds);
    productsBySku
      ..clear()
      ..addAll(loaded.productsBySku);
    categoryIds
      ..clear()
      ..addAll(loaded.categoryIds);
    supplierIds
      ..clear()
      ..addAll(loaded.supplierIds);
    customerIds
      ..clear()
      ..addAll(loaded.customerIds);
    expenseCategoryIds
      ..clear()
      ..addAll(loaded.expenseCategoryIds);
    invoiceIds
      ..clear()
      ..addAll(loaded.invoiceIds);
    billIds
      ..clear()
      ..addAll(loaded.billIds);
  }

  int get posDaysToSimulate => heavyVolume ? 25 : 8;
  int get checkoutsPerDay => heavyVolume ? 20 : 4;
  int get extraExpensesCount => heavyVolume ? 40 : 8;

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    String? token,
    Object? body,
    int? expectedStatus,
    List<int>? allowedStatuses,
  }) async {
    final uri = Uri.parse('$apiUrl$path');
    final effectiveToken = token ?? ownerToken;
    final headers = <String, String>{
      if (body != null) 'Content-Type': 'application/json',
      if (effectiveToken.isNotEmpty)
        'Authorization': 'Bearer $effectiveToken',
    };
    final encoded = body != null ? jsonEncode(body) : null;

    Future<http.Response> execRequest() async {
      switch (method.toUpperCase()) {
        case 'GET':
          return tracer.get(uri, headers: headers);
        case 'POST':
          return tracer.post(uri, headers: headers, body: encoded);
        case 'PUT':
          return tracer.put(uri, headers: headers, body: encoded);
        case 'PATCH':
          return tracer.patch(uri, headers: headers, body: encoded);
        case 'DELETE':
          return tracer.delete(uri, headers: headers, body: encoded);
        default:
          throw ArgumentError('Unsupported HTTP method: $method');
      }
    }

    late http.Response resp;
    if (expectedStatus != null) {
      resp = await tracer.expectStatus(expectedStatus, execRequest);
    } else if (allowedStatuses != null) {
      resp = await tracer.allowStatuses(allowedStatuses, execRequest);
    } else {
      resp = await execRequest();
    }

    final ok = expectedStatus != null
        ? resp.statusCode == expectedStatus
        : allowedStatuses != null
            ? allowedStatuses.contains(resp.statusCode)
            : (resp.statusCode >= 200 && resp.statusCode < 300);

    if (!ok) {
      throw TestFailure(
        '$method $path failed with HTTP ${resp.statusCode} '
        '(expected ${expectedStatus ?? allowedStatuses ?? "2xx"}): ${resp.body}',
      );
    }

    if (resp.body.isEmpty) return <String, dynamic>{'statusCode': resp.statusCode};
    final decoded = jsonDecode(resp.body);
    if (decoded is Map<String, dynamic>) {
      return <String, dynamic>{...decoded, '_status': resp.statusCode};
    }
    return <String, dynamic>{'data': decoded, '_status': resp.statusCode};
  }

  Future<Map<String, dynamic>> getJson(String path, {String? token}) =>
      request('GET', path, token: token);

  Future<Map<String, dynamic>> postJson(
    String path,
    Object? body, {
    String? token,
    int? expectedStatus,
  }) =>
      request('POST', path, token: token, body: body, expectedStatus: expectedStatus);

  Future<Map<String, dynamic>> putJson(String path, Object? body, {String? token}) =>
      request('PUT', path, token: token, body: body);

  Future<Map<String, dynamic>> patchJson(String path, Object? body, {String? token}) =>
      request('PATCH', path, token: token, body: body);

  Future<Map<String, dynamic>> deleteJson(
    String path, {
    String? token,
    int? expectedStatus,
  }) =>
      request('DELETE', path, token: token, expectedStatus: expectedStatus);

  /// Computes a standard 6-digit RFC 6238 TOTP code from a Base32 secret
  /// matching backend `otplib` verification.
  static Future<String> generateTotp(String base32Secret) async {
    final secretBytes = _decodeBase32(base32Secret);
    final counter = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 ~/ 30;
    final msg = Uint8List(8);
    var value = counter;
    for (int i = 7; i >= 0; i--) {
      msg[i] = value & 0xff;
      value >>= 8;
    }

    final hmac = Hmac.sha1();
    final mac = await hmac.calculateMac(msg, secretKey: SecretKey(secretBytes));
    final bytes = mac.bytes;
    final offset = bytes[bytes.length - 1] & 0x0f;
    final binary = ((bytes[offset] & 0x7f) << 24) |
        ((bytes[offset + 1] & 0xff) << 16) |
        ((bytes[offset + 2] & 0xff) << 8) |
        (bytes[offset + 3] & 0xff);
    final otp = binary % 1000000;
    return otp.toString().padLeft(6, '0');
  }

  static List<int> _decodeBase32(String input) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    final clean = input.toUpperCase().replaceAll(RegExp(r'[^A-Z2-7]'), '');
    final out = <int>[];
    var buffer = 0;
    var bitsLeft = 0;
    for (final codeUnit in clean.codeUnits) {
      final val = alphabet.indexOf(String.fromCharCode(codeUnit));
      if (val < 0) continue;
      buffer = (buffer << 5) | val;
      bitsLeft += 5;
      if (bitsLeft >= 8) {
        out.add((buffer >> (bitsLeft - 8)) & 0xff);
        bitsLeft -= 8;
      }
    }
    return out;
  }

  static double parseBhd(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '0') ?? 0.0;
  }

  static String isoDaysAgo(int daysAgo, {int hour = 10}) {
    final dt = DateTime.now().toUtc().subtract(Duration(days: daysAgo));
    return DateTime.utc(dt.year, dt.month, dt.day, hour, 15).toIso8601String();
  }

  static String dateOnlyDaysAgo(int daysAgo) {
    final dt = DateTime.now().toUtc().subtract(Duration(days: daysAgo));
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }
}

/// Pumps frames until [finder] locates a widget or throws [TestFailure].
Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 25),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  throw TestFailure('Timed out waiting for widget: $finder');
}

/// Drains any pending Flutter framework exceptions and fails loudly if any occurred.
void assertNoFlutterErrors(WidgetTester tester, String stage) {
  final err = tester.takeException();
  if (err != null) {
    throw TestFailure('Flutter layout/runtime exception during "$stage": $err');
  }
}
