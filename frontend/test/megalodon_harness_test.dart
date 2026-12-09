import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../integration_test/month_sim/accounting_oracle.dart';
import '../integration_test/month_sim/sim_context.dart';
import '../integration_test/month_sim/tracing_http_client.dart';

void main() {
  group('Fils exact integer-fils arithmetic', () {
    test('parses whole, 1-3 decimal, negative, and HALF_UP 4-decimal BHD values', () {
      expect(Fils.parse('0'), 0);
      expect(Fils.parse('12.5'), 12500);
      expect(Fils.parse('12.345'), 12345);
      expect(Fils.parse('-4.025'), -4025);
      expect(Fils.parse('1.0005'), 1001); // ROUND_HALF_UP
      expect(Fils.parse('1.0004'), 1000);
      expect(Fils.parse(10), 10000);
      expect(Fils.parse(3.125), 3125);

      expect(Fils.format(12345), '12.345');
      expect(Fils.format(-4025), '-4.025');
      expect(Fils.format(5), '0.005');
    });

    test('throws FormatException on null, empty, or malformed input', () {
      expect(() => Fils.parse(null), throwsFormatException);
      expect(() => Fils.parse(''), throwsFormatException);
      expect(() => Fils.parse('12.34BHD'), throwsFormatException);
    });
  });

  group('TracingHttpClient', () {
    test('evicts oldest entries beyond 50-request ring buffer and redacts secrets', () async {
      final mock = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'ok': true,
            'token': 'secret-jwt-value',
            'nested': {'refreshToken': 'secret-refresh', 'safe': 'visible'},
          }),
          200,
          headers: {'x-request-id': 'req-${req.url.pathSegments.last}'},
        );
      });

      final tracer = TracingHttpClient(mock, maxEntries: 50);
      for (var i = 0; i < 60; i++) {
        await tracer.post(
          Uri.parse('http://localhost:3000/api/v1/item/$i'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'password': 'my-password', 'amount': i}),
        );
      }

      expect(tracer.entries.length, 50);
      expect(tracer.entries.first.url, endsWith('/item/10'));
      expect(tracer.entries.last.url, endsWith('/item/59'));
      expect(tracer.entries.last.requestBody, contains('[REDACTED]'));
      expect(tracer.entries.last.requestBody, isNot(contains('my-password')));
      expect(tracer.entries.last.responseBody, contains('[REDACTED]'));
      expect(tracer.entries.last.responseBody, isNot(contains('secret-jwt-value')));
      expect(tracer.entries.last.responseBody, isNot(contains('secret-refresh')));
      expect(tracer.trapped5xx, isEmpty);
      expect(tracer.trapped4xx, isEmpty);
    });

    test('traps unexpected 4xx/5xx while allowing expectStatus negative tests', () async {
      var code = 403;
      final mock = MockClient((_) async => http.Response('{"error":"denied"}', code));
      final tracer = TracingHttpClient(mock);

      // Expected 403 must NOT trigger trapped4xx
      await tracer.expectStatus(403, () => tracer.get(Uri.parse('http://localhost/a')));
      expect(tracer.trapped4xx, isEmpty);

      // Unexpected 404 MUST trigger trapped4xx
      code = 404;
      await tracer.get(Uri.parse('http://localhost/b'));
      expect(tracer.trapped4xx.length, 1);

      // 500 MUST trigger trapped5xx even if allowStatuses is empty
      code = 500;
      await tracer.get(Uri.parse('http://localhost/c'));
      expect(tracer.trapped5xx.length, 1);
    });
  });

  group('MonthSimContext checkpoint serialization', () {
    test('round-trips toJson and fromJson cleanly', () {
      final ctx = MonthSimContext(
        apiUrl: 'http://127.0.0.1:3000',
        ownerEmail: 'owner@apex.bh',
        ownerPassword: 'Password!2026',
        heavyVolume: true,
      )
        ..ownerToken = 'jwt-owner'
        ..ownerUserId = 'user-1'
        ..companyId = 'comp-1'
        ..adminToken = 'jwt-admin'
        ..lastTokenRefreshUtc = '2026-12-08T00:00:00Z';
      ctx.accountsByCode['1010'] = 'acc-1010';
      ctx.productIds.addAll(['prod-1', 'prod-2']);
      ctx.productsBySku['SKU-1'] = {'id': 'prod-1', 'name': 'Croissant'};
      ctx.supplierIds.add('sup-1');
      ctx.customerIds.add('cust-1');
      ctx.invoiceIds.add('inv-1');
      ctx.billIds.add('bill-1');

      final restored = MonthSimContext.fromJson(ctx.toJson());
      expect(restored.apiUrl, ctx.apiUrl);
      expect(restored.ownerEmail, ctx.ownerEmail);
      expect(restored.heavyVolume, isTrue);
      expect(restored.ownerToken, 'jwt-owner');
      expect(restored.companyId, 'comp-1');
      expect(restored.accountsByCode['1010'], 'acc-1010');
      expect(restored.productIds, ['prod-1', 'prod-2']);
      expect(restored.productsBySku['SKU-1']?['name'], 'Croissant');
      expect(restored.billIds, ['bill-1']);
    });
  });
}
