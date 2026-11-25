import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../database/local_database.dart';
import '../database/outbox_repository.dart';
import '../network/api_client.dart';

enum SyncStatus { idle, syncing, offline, error }

/// Background Synchronization Engine for Apex V1.1.0 Offline-First Architecture.
/// Manages asynchronous 2-way syncing between local SQLite and cloud PostgreSQL.
class SyncEngine extends ChangeNotifier {
  final ApiClient apiClient;

  SyncStatus _status = SyncStatus.idle;
  bool _isOnline = true;
  int _pendingCount = 0;
  DateTime? _lastSyncTime;
  String? _lastError;
  Timer? _syncTimer;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  SyncEngine({required this.apiClient, bool autoStart = false}) {
    if (autoStart) {
      start();
    }
  }

  void start() {
    _initConnectivityListener();
    _startPeriodicSync();
  }

  SyncStatus get status => _status;
  bool get isOnline => _isOnline;
  int get pendingCount => _pendingCount;
  DateTime? get lastSyncTime => _lastSyncTime;
  String? get lastError => _lastError;

  void _initConnectivityListener() {
    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
      final online = results.any((r) => r != ConnectivityResult.none);
      if (online != _isOnline) {
        _isOnline = online;
        notifyListeners();
        if (_isOnline) {
          syncNow();
        }
      }
    });
  }

  void _startPeriodicSync() {
    _syncTimer?.cancel();
    // Non-blocking hourly background cloud backup replication (default: 1 hour)
    _syncTimer = Timer.periodic(const Duration(hours: 1), (_) => syncNow());
  }

  /// Triggers an immediate 2-way sync cycle.
  Future<void> syncNow() async {
    if (_status == SyncStatus.syncing) return;
    if (!LocalDatabase.isInitialized) return;

    try {
      _status = SyncStatus.syncing;
      notifyListeners();

      // 1. Push pending local mutations to cloud
      await _pushMutations();

      // 2. Pull incremental updates from cloud
      await _pullUpdates();

      // 3. Update pending count
      _pendingCount = await OutboxRepository.getPendingCount();
      _lastSyncTime = DateTime.now();
      _lastError = null;
      _status = SyncStatus.idle;
    } catch (e) {
      _lastError = e.toString();
      _status = _isOnline ? SyncStatus.error : SyncStatus.offline;
    } finally {
      notifyListeners();
    }
  }

  /// Pushes un-synchronized local outbox mutations to the cloud server.
  Future<void> _pushMutations() async {
    final pending = await OutboxRepository.getPendingMutations(limit: 50);
    if (pending.isEmpty) return;

    final payload = {
      'deviceId': 'desktop-client',
      'mutations': pending.map((m) => m.toSyncPayload()).toList(),
    };

    final response = await apiClient.postJson('/api/v1/sync/push', payload);
    final processed = (response['processed'] as List?)?.whereType<String>().toList() ?? [];
    final failed = (response['failed'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];

    if (processed.isNotEmpty) {
      await OutboxRepository.markSynced(processed);
    }

    for (final f in failed) {
      final id = f['id']?.toString();
      final err = f['error']?.toString() ?? 'Sync failed';
      if (id != null) {
        await OutboxRepository.recordFailure(id, err);
      }
    }
  }

  /// Pulls newly created/updated cloud records into local SQLite tables.
  Future<void> _pullUpdates() async {
    final db = LocalDatabase.instance;
    final metadataRows = await db.query(
      'sync_metadata',
      where: 'key = ?',
      whereArgs: ['last_sync_timestamp'],
    );

    String? since;
    if (metadataRows.isNotEmpty) {
      since = metadataRows.first['value']?.toString();
    }

    final queryParams = since != null ? '?since=$since' : '';
    final response = await apiClient.getJson('/api/v1/sync/pull$queryParams');

    final batch = db.batch();

    // Ingest Products
    if (response['products'] is List) {
        for (final p in (response['products'] as List).whereType<Map<String, dynamic>>()) {
          batch.insert(
            'local_products',
            {
              'id': p['id']?.toString() ?? '',
              'company_id': p['companyId']?.toString() ?? '',
              'sku': p['sku']?.toString() ?? '',
              'barcode': p['barcode']?.toString(),
              'name': p['name']?.toString() ?? '',
              'cost_price': (p['costPrice'] as num?)?.toDouble() ?? 0.0,
              'selling_price': (p['sellingPrice'] as num?)?.toDouble() ?? 0.0,
              'stock_quantity': (p['stockQuantity'] as num?)?.toInt() ?? 0,
              'min_threshold': (p['minThreshold'] as num?)?.toInt() ?? 5,
              'category_id': p['categoryId']?.toString(),
              'category_name': p['category'] is Map ? p['category']['name']?.toString() : null,
              'unit': p['unit']?.toString() ?? 'pcs',
              'tax_rate': (p['taxRate'] as num?)?.toDouble() ?? 0.10,
              'updated_at': p['updatedAt']?.toString() ?? DateTime.now().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      // Ingest Categories
      if (response['categories'] is List) {
        for (final c in (response['categories'] as List).whereType<Map<String, dynamic>>()) {
          batch.insert(
            'local_categories',
            {
              'id': c['id']?.toString() ?? '',
              'company_id': c['companyId']?.toString() ?? '',
              'name': c['name']?.toString() ?? '',
              'color_hex': c['colorHex']?.toString(),
              'updated_at': c['createdAt']?.toString() ?? DateTime.now().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      // Ingest Customers
      if (response['customers'] is List) {
        for (final c in (response['customers'] as List).whereType<Map<String, dynamic>>()) {
          batch.insert(
            'local_customers',
            {
              'id': c['id']?.toString() ?? '',
              'company_id': c['companyId']?.toString() ?? '',
              'name': c['name']?.toString() ?? '',
              'phone': c['phone']?.toString(),
              'email': c['email']?.toString(),
              'category': c['category']?.toString() ?? 'REGULAR',
              'cr_number': c['crNumber']?.toString(),
              'vat_number': c['vatNumber']?.toString(),
              'receivables_balance': (c['receivablesBalance'] as num?)?.toDouble() ?? 0.0,
              'payables_balance': (c['payablesBalance'] as num?)?.toDouble() ?? 0.0,
              'updated_at': c['createdAt']?.toString() ?? DateTime.now().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      await batch.commit(noResult: true);

      // Record server time as new last_sync_timestamp
      if (response['serverTime'] != null) {
        await db.insert(
          'sync_metadata',
          {
            'key': 'last_sync_timestamp',
            'value': response['serverTime'].toString(),
            'updated_at': DateTime.now().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _connectivitySub?.cancel();
    super.dispose();
  }
}
