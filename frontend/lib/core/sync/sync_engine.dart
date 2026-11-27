import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../database/local_database.dart';
import '../database/local_repository.dart';
import '../database/outbox_repository.dart';
import '../models/apex_models.dart';
import '../network/api_client.dart';

enum SyncStatus { idle, syncing, offline, error }

/// Background Synchronization Engine for Apex v1.2.1 Offline-First Architecture.
/// Manages asynchronous 2-way syncing between local SQLite and cloud PostgreSQL.
class SyncEngine extends ChangeNotifier {
  final ApiClient apiClient;
  VoidCallback? onPullCompleted;

  SyncStatus _status = SyncStatus.idle;
  bool _isOnline = true;
  int _pendingCount = 0;
  DateTime? _lastSyncTime;
  String? _lastError;
  Timer? _syncTimer;
  Timer? _initialSyncTimer;
  bool _disposed = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  SyncEngine({
    required this.apiClient,
    this.onPullCompleted,
    bool autoStart = false,
  }) {
    if (autoStart) {
      start();
    }
  }

  void start() {
    if (_disposed) return;
    _connectivitySub?.cancel();
    _initialSyncTimer?.cancel();
    _initConnectivityListener();
    _startPeriodicSync();
    // Kick off non-blocking initial delta sync shortly after workspace opens.
    _initialSyncTimer = Timer(const Duration(milliseconds: 800), () {
      if (!_disposed && _syncTimer != null) unawaited(syncNow());
    });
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
    // Non-blocking periodic background synchronization every 2 minutes
    _syncTimer = Timer.periodic(const Duration(minutes: 2), (_) => syncNow());
  }

  /// Exposed for explicit incremental pulls before background module refreshes.
  Future<void> pullNow() async {
    if (_status == SyncStatus.syncing || !LocalDatabase.isInitialized) return;
    try {
      await _pullUpdates();
      onPullCompleted?.call();
    } catch (_) {}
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

    final queryParams = since != null && since.isNotEmpty
        ? '?limit=500&since=${Uri.encodeQueryComponent(since)}'
        : '?limit=500';
    final response = await apiClient.getJson('/api/v1/sync/pull$queryParams');

    final batch = db.batch();
    String detectedCompanyId = '';

    // Ingest Products (with description & created_at preserved)
    if (response['products'] is List) {
      for (final p in (response['products'] as List).whereType<Map<String, dynamic>>()) {
        final cid = p['companyId']?.toString() ?? '';
        if (detectedCompanyId.isEmpty && cid.isNotEmpty) detectedCompanyId = cid;
        batch.insert(
          'local_products',
          {
            'id': p['id']?.toString() ?? '',
            'company_id': cid,
            'sku': p['sku']?.toString() ?? '',
            'barcode': p['barcode']?.toString(),
            'name': p['name']?.toString() ?? '',
            'description': p['description']?.toString(),
            'cost_price': (p['costPrice'] as num?)?.toDouble() ?? 0.0,
            'selling_price': (p['sellingPrice'] as num?)?.toDouble() ?? 0.0,
            'stock_quantity': (p['stockQuantity'] as num?)?.toInt() ?? 0,
            'min_threshold': (p['minThreshold'] as num?)?.toInt() ?? 5,
            'category_id': p['categoryId']?.toString(),
            'category_name': p['category'] is Map ? p['category']['name']?.toString() : null,
            'unit': p['unit']?.toString() ?? 'pcs',
            'tax_rate': (p['taxRate'] as num?)?.toDouble() ?? 0.10,
            'created_at': p['createdAt']?.toString() ?? p['updatedAt']?.toString() ?? DateTime.now().toIso8601String(),
            'updated_at': p['updatedAt']?.toString() ?? DateTime.now().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }

    // Ingest Categories
    if (response['categories'] is List) {
      for (final c in (response['categories'] as List).whereType<Map<String, dynamic>>()) {
        final cid = c['companyId']?.toString() ?? '';
        if (detectedCompanyId.isEmpty && cid.isNotEmpty) detectedCompanyId = cid;
        batch.insert(
          'local_categories',
          {
            'id': c['id']?.toString() ?? '',
            'company_id': cid,
            'name': c['name']?.toString() ?? '',
            'color_hex': c['colorHex']?.toString(),
            'updated_at': c['createdAt']?.toString() ?? DateTime.now().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }

    // Ingest Suppliers
    if (response['suppliers'] is List) {
      for (final s in (response['suppliers'] as List).whereType<Map<String, dynamic>>()) {
        final cid = s['companyId']?.toString() ?? '';
        if (detectedCompanyId.isEmpty && cid.isNotEmpty) detectedCompanyId = cid;
        batch.insert(
          'local_suppliers',
          {
            'id': s['id']?.toString() ?? '',
            'company_id': cid,
            'name': s['name']?.toString() ?? '',
            'contact_person': s['contactPerson']?.toString(),
            'email': s['email']?.toString(),
            'phone': s['phone']?.toString(),
            'created_at': s['createdAt']?.toString() ?? DateTime.now().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }

    // Ingest Customers
    if (response['customers'] is List) {
      for (final c in (response['customers'] as List).whereType<Map<String, dynamic>>()) {
        final cid = c['companyId']?.toString() ?? '';
        if (detectedCompanyId.isEmpty && cid.isNotEmpty) detectedCompanyId = cid;
        batch.insert(
          'local_customers',
          {
            'id': c['id']?.toString() ?? '',
            'company_id': cid,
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

    // Ingest Accounts (Chart of Accounts with live balances, replacing placeholders)
    if (response['accounts'] is List) {
      final rawAccs = (response['accounts'] as List).whereType<Map<String, dynamic>>().toList();
      if (rawAccs.isNotEmpty) {
        final cid = rawAccs.first['companyId']?.toString() ?? detectedCompanyId;
        if (cid.isNotEmpty) {
          final parsed = rawAccs.map(AccountModel.fromJson).toList();
          await LocalRepository.saveAccounts(parsed, cid);
        }
      }
    }

    // Ingest Journal Entries
    if (response['journalEntries'] is List) {
      final rawJournals = (response['journalEntries'] as List).whereType<Map<String, dynamic>>().toList();
      if (rawJournals.isNotEmpty) {
        final cid = rawJournals.first['companyId']?.toString() ?? detectedCompanyId;
        if (cid.isNotEmpty) {
          final parsed = rawJournals.map(JournalEntryModel.fromJson).toList();
          await LocalRepository.saveJournalEntries(parsed, cid);
        }
      }
    }

    // Ingest Expenses
    if (response['expenses'] is List) {
      final rawExps = (response['expenses'] as List).whereType<Map<String, dynamic>>().toList();
      if (rawExps.isNotEmpty) {
        final cid = rawExps.first['companyId']?.toString() ?? detectedCompanyId;
        if (cid.isNotEmpty) {
          final parsed = rawExps.map(ExpenseModel.fromJson).toList();
          await LocalRepository.saveExpenses(parsed, cid);
        }
      }
    }

    // Ingest Sales
    if (response['sales'] is List) {
      final rawSales = (response['sales'] as List).whereType<Map<String, dynamic>>().toList();
      if (rawSales.isNotEmpty) {
        final cid = rawSales.first['companyId']?.toString() ?? detectedCompanyId;
        if (cid.isNotEmpty) {
          await LocalRepository.saveCloudSales(rawSales, cid);
        }
      }
    }

    // Ingest Expense Categories, Recurring Expenses, Members, Roles & Activity Logs
    if (detectedCompanyId.isNotEmpty) {
      if (response['expenseCategories'] is List) {
        final list = (response['expenseCategories'] as List)
            .whereType<Map<String, dynamic>>()
            .map(ExpenseCategoryModel.fromJson)
            .toList();
        await LocalRepository.saveExpenseCategories(list, detectedCompanyId);
      }
      if (response['recurringExpenses'] is List) {
        final list = (response['recurringExpenses'] as List)
            .whereType<Map<String, dynamic>>()
            .map(RecurringExpenseModel.fromJson)
            .toList();
        await LocalRepository.saveRecurringExpenses(list, detectedCompanyId);
      }
      if (response['members'] is List) {
        final list = (response['members'] as List)
            .whereType<Map<String, dynamic>>()
            .map(MemberModel.fromJson)
            .toList();
        await LocalRepository.saveMembers(list, detectedCompanyId);
      }
      if (response['roles'] is List) {
        final list = (response['roles'] as List)
            .whereType<Map<String, dynamic>>()
            .map(RoleModel.fromJson)
            .toList();
        await LocalRepository.saveRoles(list, detectedCompanyId);
      }
      if (response['activityLogs'] is List) {
        final list = (response['activityLogs'] as List)
            .whereType<Map<String, dynamic>>()
            .map(ActivityLogModel.fromJson)
            .toList();
        await LocalRepository.saveActivityLogs(list, detectedCompanyId);
      }
    }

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

    onPullCompleted?.call();
  }

  @override
  void dispose() {
    _disposed = true;
    _initialSyncTimer?.cancel();
    _syncTimer?.cancel();
    _connectivitySub?.cancel();
    super.dispose();
  }
}
