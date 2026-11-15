import 'dart:convert';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'local_database.dart';

class OutboxMutation {
  final String id;
  final String companyId;
  final String entityType;
  final String action;
  final String entityId;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
  final String status;
  final int attempts;
  final String? lastError;

  OutboxMutation({
    required this.id,
    required this.companyId,
    required this.entityType,
    required this.action,
    required this.entityId,
    required this.payload,
    required this.createdAt,
    this.status = 'PENDING',
    this.attempts = 0,
    this.lastError,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'company_id': companyId,
        'entity_type': entityType,
        'action': action,
        'entity_id': entityId,
        'payload_json': jsonEncode(payload),
        'created_at': createdAt.toUtc().toIso8601String(),
        'status': status,
        'attempts': attempts,
        'last_error': lastError,
      };

  factory OutboxMutation.fromMap(Map<String, dynamic> map) {
    Map<String, dynamic> parsedPayload = {};
    try {
      parsedPayload = jsonDecode(map['payload_json'] as String) as Map<String, dynamic>;
    } catch (_) {}

    return OutboxMutation(
      id: map['id'] as String,
      companyId: map['company_id'] as String,
      entityType: map['entity_type'] as String,
      action: map['action'] as String,
      entityId: map['entity_id'] as String,
      payload: parsedPayload,
      createdAt: DateTime.tryParse(map['created_at'] as String) ?? DateTime.now(),
      status: map['status'] as String? ?? 'PENDING',
      attempts: (map['attempts'] as num?)?.toInt() ?? 0,
      lastError: map['last_error'] as String?,
    );
  }

  Map<String, dynamic> toSyncPayload() => {
        'id': id,
        'entityType': entityType,
        'action': action,
        'entityId': entityId,
        'payload': payload,
        'clientTimestamp': createdAt.toUtc().toIso8601String(),
      };
}

/// Repository responsible for atomic local mutation enqueueing and background sync dequeuing.
class OutboxRepository {
  /// Enqueues a mutation into the local outbox.
  /// If [executor] is provided (e.g. an ongoing db.transaction block), uses that executor.
  static Future<void> enqueue({
    required String id,
    required String companyId,
    required String entityType,
    required String action,
    required String entityId,
    required Map<String, dynamic> payload,
    DatabaseExecutor? executor,
  }) async {
    final exec = executor ?? LocalDatabase.instance;
    final mutation = OutboxMutation(
      id: id,
      companyId: companyId,
      entityType: entityType,
      action: action,
      entityId: entityId,
      payload: payload,
      createdAt: DateTime.now().toUtc(),
    );

    await exec.insert(
      'sync_outbox',
      mutation.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Retrieves a batch of pending mutations to send to the cloud backend.
  static Future<List<OutboxMutation>> getPendingMutations({int limit = 50}) async {
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'sync_outbox',
      where: 'status = ?',
      whereArgs: ['PENDING'],
      orderBy: 'created_at ASC',
      limit: limit,
    );
    return rows.map(OutboxMutation.fromMap).toList();
  }

  /// Marks a list of mutation IDs as successfully synchronized.
  static Future<void> markSynced(List<String> mutationIds) async {
    if (mutationIds.isEmpty) return;
    final db = LocalDatabase.instance;
    final placeholders = List.filled(mutationIds.length, '?').join(',');
    await db.rawUpdate(
      'UPDATE sync_outbox SET status = ? WHERE id IN ($placeholders)',
      ['SYNCED', ...mutationIds],
    );
  }

  /// Records an attempt error for a specific mutation.
  static Future<void> recordFailure(String mutationId, String error) async {
    final db = LocalDatabase.instance;
    await db.rawUpdate(
      'UPDATE sync_outbox SET attempts = attempts + 1, last_error = ? WHERE id = ?',
      [error, mutationId],
    );
  }

  /// Returns total count of pending mutations awaiting cloud sync.
  static Future<int> getPendingCount() async {
    final db = LocalDatabase.instance;
    final res = await db.rawQuery("SELECT COUNT(*) as count FROM sync_outbox WHERE status = 'PENDING'");
    return (res.first['count'] as num?)?.toInt() ?? 0;
  }

  /// Purges old synced entries older than 30 days to keep the SQLite database compact.
  static Future<int> purgeOldSyncedRecords({int daysOld = 30}) async {
    final db = LocalDatabase.instance;
    final cutoff = DateTime.now().subtract(Duration(days: daysOld)).toUtc().toIso8601String();
    return await db.delete(
      'sync_outbox',
      where: 'status = ? AND created_at < ?',
      whereArgs: ['SYNCED', cutoff],
    );
  }
}
