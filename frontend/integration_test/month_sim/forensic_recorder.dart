import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/database/local_database.dart';
import 'package:frontend/core/database/outbox_repository.dart';

import 'accounting_oracle.dart';
import 'error_trap.dart';
import 'sim_context.dart';

/// Captures deterministic forensic bundles on any E2E failure or AccountingViolation.
class ForensicRecorder {
  final GlobalKey forensicBoundaryKey = GlobalKey();
  final ErrorTrap errorTrap;

  ForensicRecorder({required this.errorTrap});

  static String get _artifactsBaseDir {
    const repoRoot = String.fromEnvironment('APEX_REPO_ROOT', defaultValue: '');
    if (repoRoot.isNotEmpty) {
      return '$repoRoot${Platform.pathSeparator}frontend${Platform.pathSeparator}integration_test${Platform.pathSeparator}artifacts';
    }
    return '${Directory.current.path}${Platform.pathSeparator}integration_test${Platform.pathSeparator}artifacts';
  }

  Future<T> runStep<T>(
    String stepKey, {
    required MonthSimContext ctx,
    WidgetTester? tester,
    bool verifyOracle = true,
    bool checkLocalSqlite = false,
    bool failOnUnexpected4xx = false,
    required Future<T> Function() body,
  }) async {
    errorTrap.clear();
    ctx.tracer.clearTraps();
    try {
      final res = await body();
      errorTrap.assertZeroTrappedErrors(
        stepKey,
        httpTracer: ctx.tracer,
        failOnUnexpected4xx: failOnUnexpected4xx,
      );
      if (verifyOracle) {
        await AccountingOracle.assertClean(
          ctx,
          checkLocalSqlite: checkLocalSqlite,
          label: stepKey,
        );
      }
      return res;
    } catch (err, st) {
      await _writeBundle(stepKey, err, st, ctx: ctx, tester: tester);
      rethrow;
    }
  }

  Future<void> _writeBundle(
    String stepKey,
    Object err,
    StackTrace st, {
    required MonthSimContext ctx,
    WidgetTester? tester,
  }) async {
    final now = DateTime.now().toUtc();
    final stamp =
        '${now.year.toString().padLeft(4, '0')}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    final safeKey = stepKey.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final dir = Directory('$_artifactsBaseDir${Platform.pathSeparator}${stamp}_$safeKey');
    await dir.create(recursive: true);

    // 1. screenshot.png (via RepaintBoundary when UI is mounted)
    if (tester != null && forensicBoundaryKey.currentContext != null) {
      try {
        final renderObj = forensicBoundaryKey.currentContext!.findRenderObject();
        if (renderObj is RenderRepaintBoundary) {
          final image = await renderObj.toImage(pixelRatio: 1.0);
          final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
          if (byteData != null) {
            await File('${dir.path}${Platform.pathSeparator}screenshot.png')
                .writeAsBytes(byteData.buffer.asUint8List());
          }
        }
      } catch (_) {}
    }

    // 2. widget_tree.txt
    if (tester != null) {
      try {
        final dump = WidgetsBinding.instance.rootElement?.toStringDeep() ?? 'No mounted rootElement';
        final capped = dump.length > 65536 ? '${dump.substring(0, 65536)}\n...[truncated]' : dump;
        await File('${dir.path}${Platform.pathSeparator}widget_tree.txt').writeAsString(capped);
      } catch (_) {}
    }

    // 3. http_trace.json (last 50 redacted calls)
    final traces = ctx.tracer.entries.map((e) => e.toJson()).toList();
    await File('${dir.path}${Platform.pathSeparator}http_trace.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(traces));

    // 4. sqlite_outbox.json
    if (LocalDatabase.isInitialized) {
      try {
        final db = LocalDatabase.instance;
        final pending = await OutboxRepository.getPendingMutations(limit: 100);
        final expCount = (await db.rawQuery('SELECT COUNT(*) as c FROM local_expenses')).first['c'];
        final purCount = (await db.rawQuery('SELECT COUNT(*) as c FROM local_purchases')).first['c'];
        final invCount = (await db.rawQuery('SELECT COUNT(*) as c FROM local_invoices')).first['c'];
        await File('${dir.path}${Platform.pathSeparator}sqlite_outbox.json').writeAsString(
          const JsonEncoder.withIndent('  ').convert({
            'pendingCount': pending.length,
            'pendingMutations': pending.map((m) => m.toMap()).toList(),
            'rowCounts': {
              'local_expenses': expCount,
              'local_purchases': purCount,
              'local_invoices': invCount,
            },
          }),
        );
      } catch (_) {}
    }

    // 5. accounting_diff.json
    Map<String, dynamic>? accountingDiff;
    if (err is AccountingViolation) {
      accountingDiff = err.toJson();
      await File('${dir.path}${Platform.pathSeparator}accounting_diff.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(accountingDiff));
    }

    // 6. failure_report.json
    final failedHttp = ctx.tracer.entries
        .where((e) => e.statusCode >= 400)
        .map((e) => {
              'method': e.method,
              'path': Uri.tryParse(e.url)?.path ?? e.url,
              'status': e.statusCode,
              if (e.requestId != null) 'requestId': e.requestId,
            })
        .toList();

    final rerunCmd =
        'flutter test integration_test/full_month_e2e_test.dart -d windows --dart-define=MEGALODON_MODE=resume --dart-define=MEGALODON_ONLY=$stepKey';
    final report = {
      'step': stepKey,
      'timestampUtc': now.toIso8601String(),
      'errorType': err.runtimeType.toString(),
      'message': err.toString(),
      'stackTopFrames': st.toString().split('\n').take(10).toList(),
      'trappedFlutterErrors': errorTrap.trappedFlutterErrors,
      'trappedAsyncErrors': errorTrap.trappedAsyncErrors,
      'failedHttpCalls': failedHttp,
      if (accountingDiff != null) 'accountingDiff': accountingDiff,
      'rerunCommand': rerunCmd,
    };

    final reportFile = File('${dir.path}${Platform.pathSeparator}failure_report.json');
    await reportFile.writeAsString(const JsonEncoder.withIndent('  ').convert(report));
    // ignore: avoid_print
    print('\n[FORENSIC BUNDLE] ${reportFile.absolute.path}');
    // ignore: avoid_print
    print('[RERUN COMMAND]   $rerunCmd\n');
  }
}
