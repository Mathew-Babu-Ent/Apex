import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'sim_context.dart';

/// Manages Phase 4 Postgres + Redis + [MonthSimContext] checkpoints for
/// sub-minute `MEGALODON_MODE=seed` / `resume` runs on local Docker.
class CheckpointManager {
  CheckpointManager({
    this.checkpointDirPath = 'integration_test/.checkpoints/phase4',
    this.pgContainer = 'apex-e2e-postgres',
    this.pgUser = 'apex_e2e',
    this.pgDatabase = 'apex_e2e',
    this.redisContainer = 'apex-e2e-redis',
  });

  final String checkpointDirPath;
  final String pgContainer;
  final String pgUser;
  final String pgDatabase;
  final String redisContainer;

  Directory get _dir => Directory(checkpointDirPath);
  File get _dumpFile => File('${_dir.path}/db.dump');
  File get _contextFile => File('${_dir.path}/sim_context.json');

  bool exists() => _dumpFile.existsSync() && _contextFile.existsSync();

  /// Saves a binary Postgres custom-format dump plus `sim_context.json`.
  Future<void> savePhase4Checkpoint(MonthSimContext ctx) async {
    _dir.createSync(recursive: true);

    final dumpBytes = await _runDockerBytes([
      'exec',
      pgContainer,
      'pg_dump',
      '-U',
      pgUser,
      '-d',
      pgDatabase,
      '-Fc',
      '--no-owner',
      '--no-privileges',
    ]);
    await _dumpFile.writeAsBytes(dumpBytes, flush: true);

    ctx.lastTokenRefreshUtc = DateTime.now().toUtc().toIso8601String();
    await _contextFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(ctx.toJson()),
      flush: true,
    );
  }

  /// Restores the Phase 4 Postgres dump, flushes Redis, and hydrates [ctx].
  /// Also refreshes [ctx.ownerToken] if the checkpoint is older than 15 minutes.
  Future<void> restorePhase4Checkpoint(MonthSimContext ctx) async {
    if (!exists()) {
      throw TestFailure(
        'Phase 4 checkpoint not found at ${_dir.path}. '
        'Run Megalodon with MEGALODON_MODE=seed (or full) first.',
      );
    }

    // 1. Terminate active connections so drop/recreate succeeds cleanly.
    await _runDockerText([
      'exec',
      pgContainer,
      'psql',
      '-U',
      pgUser,
      '-d',
      'postgres',
      '-c',
      "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$pgDatabase' AND pid <> pg_backend_pid();",
    ]);

    await _runDockerText([
      'exec',
      pgContainer,
      'psql',
      '-U',
      pgUser,
      '-d',
      'postgres',
      '-c',
      'DROP DATABASE IF EXISTS $pgDatabase;',
    ]);

    await _runDockerText([
      'exec',
      pgContainer,
      'psql',
      '-U',
      pgUser,
      '-d',
      'postgres',
      '-c',
      'CREATE DATABASE $pgDatabase OWNER $pgUser;',
    ]);

    // 2. Stream db.dump into pg_restore inside the container.
    final dumpBytes = await _dumpFile.readAsBytes();
    final proc = await Process.start('docker', [
      'exec',
      '-i',
      pgContainer,
      'pg_restore',
      '-U',
      pgUser,
      '-d',
      pgDatabase,
      '--no-owner',
      '--no-privileges',
      '--exit-on-error',
    ]);
    proc.stdin.add(dumpBytes);
    await proc.stdin.close();
    final stderrText = await utf8.decodeStream(proc.stderr);
    final code = await proc.exitCode;
    if (code != 0) {
      throw TestFailure('pg_restore failed (exit $code): $stderrText');
    }

    // 3. Clear Redis rate-limit / BullMQ / cache state.
    await _runDockerText([
      'exec',
      redisContainer,
      'redis-cli',
      'FLUSHALL',
    ]);

    // 4. Hydrate MonthSimContext from sim_context.json.
    final raw = await _contextFile.readAsString();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    ctx.hydrateFrom(decoded);

    // 5. Refresh owner JWT if checkpoint is older than 15 minutes (or missing timestamp).
    final refreshedAt = DateTime.tryParse(ctx.lastTokenRefreshUtc);
    final needsRefresh = refreshedAt == null ||
        DateTime.now().toUtc().difference(refreshedAt) > const Duration(minutes: 15);
    if (needsRefresh && ctx.ownerEmail.isNotEmpty && ctx.ownerPassword.isNotEmpty) {
      final loginRes = await ctx.postJson(
        '/api/v1/auth/login',
        {
          'email': ctx.ownerEmail,
          'password': ctx.ownerPassword,
        },
        token: '',
      );
      final newToken = loginRes['token']?.toString() ?? '';
      if (newToken.isNotEmpty) {
        ctx.ownerToken = newToken;
        ctx.lastTokenRefreshUtc = DateTime.now().toUtc().toIso8601String();
      }
    }
  }

  Future<String> _runDockerText(List<String> args) async {
    final res = await Process.run('docker', args);
    if (res.exitCode != 0) {
      throw TestFailure(
        'docker ${args.join(" ")} failed (exit ${res.exitCode}): ${res.stderr}',
      );
    }
    return res.stdout.toString();
  }

  Future<List<int>> _runDockerBytes(List<String> args) async {
    final proc = await Process.start('docker', args);
    final out = <int>[];
    final outDone = proc.stdout.listen(out.addAll).asFuture<void>();
    final errFuture = utf8.decodeStream(proc.stderr);
    await outDone;
    final errText = await errFuture;
    final code = await proc.exitCode;
    if (code != 0) {
      throw TestFailure('docker ${args.join(" ")} failed (exit $code): $errText');
    }
    return out;
  }
}
