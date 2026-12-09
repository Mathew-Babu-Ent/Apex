import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../config/platform_helper.dart';
import '../database/local_database.dart';
import '../database/local_repository.dart';
import '../database/outbox_repository.dart';
import '../models/apex_models.dart';
import '../network/api_client.dart';

enum SyncStatus { idle, syncing, offline, error }

typedef _ParsedPullData = ({
  String companyId,
  List<AccountModel> accounts,
  List<JournalEntryModel> journals,
  List<ExpenseModel> expenses,
  List<ExpenseCategoryModel> expenseCategories,
  List<RecurringExpenseModel> recurringExpenses,
  List<MemberModel> members,
  List<RoleModel> roles,
  List<ActivityLogModel> activityLogs,
  List<StockMovementModel> stockMovements,
  List<InvoiceModel> invoices,
  List<CreditNoteModel> creditNotes,
  List<EstimateModel> estimates,
  List<DeliveryNoteModel> deliveryNotes,
  List<ReceiptVoucherModel> receiptVouchers,
  List<PaymentVoucherModel> paymentVouchers,
  List<PurchaseBillModel> purchaseBills,
  List<PurchaseOrderModel> purchaseOrders,
  List<VendorCreditModel> vendorCredits,
  List<BankReconciliationModel> bankReconciliations,
});

double _syncDouble(dynamic v, [double fallback = 0.0]) {
  if (v == null) return fallback;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? fallback;
}

int _syncInt(dynamic v, [int fallback = 0]) {
  if (v == null) return fallback;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString()) ?? double.tryParse(v.toString())?.toInt() ?? fallback;
}

List<T> _decodeList<T>(dynamic raw, T Function(Map<String, dynamic>) fromJson) {
  if (raw is! List) return const [];
  return raw.whereType<Map<String, dynamic>>().map(fromJson).toList();
}

_ParsedPullData _parsePullModelsOffThread(Map<String, dynamic> response, String fallbackCompanyId) {
  String cid = fallbackCompanyId;

  List<AccountModel> accounts = const [];
  if (response['accounts'] is List) {
    final raw = (response['accounts'] as List).whereType<Map<String, dynamic>>().toList();
    if (raw.isNotEmpty && cid.isEmpty) cid = raw.first['companyId']?.toString() ?? '';
    accounts = raw.map(AccountModel.fromJson).toList();
  }

  List<JournalEntryModel> journals = const [];
  if (response['journalEntries'] is List) {
    final raw = (response['journalEntries'] as List).whereType<Map<String, dynamic>>().toList();
    if (raw.isNotEmpty && cid.isEmpty) cid = raw.first['companyId']?.toString() ?? '';
    journals = raw.map(JournalEntryModel.fromJson).toList();
  }

  List<ExpenseModel> expenses = const [];
  if (response['expenses'] is List) {
    final raw = (response['expenses'] as List).whereType<Map<String, dynamic>>().toList();
    if (raw.isNotEmpty && cid.isEmpty) cid = raw.first['companyId']?.toString() ?? '';
    expenses = raw.map(ExpenseModel.fromJson).toList();
  }

  final expCats = _decodeList(response['expenseCategories'], ExpenseCategoryModel.fromJson);
  final recExps = _decodeList(response['recurringExpenses'], RecurringExpenseModel.fromJson);
  final members = _decodeList(response['members'], MemberModel.fromJson);
  final roles = _decodeList(response['roles'], RoleModel.fromJson);
  final logs = _decodeList(response['activityLogs'], ActivityLogModel.fromJson);
  final stockMovements = _decodeList(response['stockMovements'], StockMovementModel.fromJson);
  final invoices = _decodeList(response['invoices'], InvoiceModel.fromJson);
  final creditNotes = _decodeList(response['creditNotes'], CreditNoteModel.fromJson);
  final estimates = _decodeList(response['estimates'], EstimateModel.fromJson);
  final deliveryNotes = _decodeList(response['deliveryNotes'], DeliveryNoteModel.fromJson);
  final receiptVouchers = _decodeList(response['receiptVouchers'], ReceiptVoucherModel.fromJson);
  final paymentVouchers = _decodeList(response['paymentVouchers'], PaymentVoucherModel.fromJson);
  final purchaseBills = _decodeList(response['purchaseBills'], PurchaseBillModel.fromJson);
  final purchaseOrders = _decodeList(response['purchaseOrders'], PurchaseOrderModel.fromJson);
  final vendorCredits = _decodeList(response['vendorCredits'], VendorCreditModel.fromJson);
  final bankReconciliations = _decodeList(response['bankReconciliations'], BankReconciliationModel.fromJson);

  return (
    companyId: cid,
    accounts: accounts,
    journals: journals,
    expenses: expenses,
    expenseCategories: expCats,
    recurringExpenses: recExps,
    members: members,
    roles: roles,
    activityLogs: logs,
    stockMovements: stockMovements,
    invoices: invoices,
    creditNotes: creditNotes,
    estimates: estimates,
    deliveryNotes: deliveryNotes,
    receiptVouchers: receiptVouchers,
    paymentVouchers: paymentVouchers,
    purchaseBills: purchaseBills,
    purchaseOrders: purchaseOrders,
    vendorCredits: vendorCredits,
    bankReconciliations: bankReconciliations,
  );
}

/// Background Synchronization Engine for Apex v1.2.1 Offline-First Architecture.
/// Flushes `sync_outbox` in scheduled batches (default: every 5 minutes) and offloads
/// heavy pull JSON parsing onto a background OS thread (`Isolate.run`) so UI/POS never stutters.
class SyncEngine extends ChangeNotifier {
  final ApiClient apiClient;
  VoidCallback? onPullCompleted;
  String Function()? getCompanyId;

  SyncStatus _status = SyncStatus.idle;
  bool _isOnline = true;
  int _pendingCount = 0;
  int _syncIntervalMinutes = 5;
  DateTime? _lastSyncTime;
  String? _lastError;
  Timer? _syncTimer;
  Timer? _initialSyncTimer;
  Future<void>? _activeSyncFuture;
  bool _resyncRequested = false;
  bool _disposed = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  SyncEngine({
    required this.apiClient,
    this.onPullCompleted,
    this.getCompanyId,
    bool autoStart = false,
    int syncIntervalMinutes = 5,
  }) {
    _syncIntervalMinutes = [0, 5, 10, 15, 30].contains(syncIntervalMinutes) ? syncIntervalMinutes : 5;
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
    unawaited(refreshPendingCount());
  }

  SyncStatus get status => _status;
  bool get isOnline => _isOnline;
  int get pendingCount => _pendingCount;
  int get syncIntervalMinutes => _syncIntervalMinutes;
  DateTime? get lastSyncTime => _lastSyncTime;
  String? get lastError => _lastError;

  Future<void> refreshPendingCount() async {
    if (!LocalDatabase.isInitialized) return;
    final count = await OutboxRepository.getPendingCount();
    if (count != _pendingCount) {
      _pendingCount = count;
      notifyListeners();
    }
  }

  void setSyncIntervalMinutes(int minutes) {
    final normalized = [0, 5, 10, 15, 30].contains(minutes) ? minutes : 5;
    if (_syncIntervalMinutes == normalized) return;
    _syncIntervalMinutes = normalized;
    if (_syncTimer != null || normalized > 0) {
      _startPeriodicSync();
    }
    notifyListeners();
  }

  void _initConnectivityListener() {
    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
      final online = results.any((r) => r != ConnectivityResult.none);
      if (online != _isOnline) {
        _isOnline = online;
        notifyListeners();
        if (_isOnline && _syncIntervalMinutes > 0) {
          unawaited(syncNow());
        }
      }
    });
  }

  void _startPeriodicSync() {
    _syncTimer?.cancel();
    _syncTimer = null;
    if (_syncIntervalMinutes <= 0) return; // 0 = Manual-only mode
    _syncTimer = Timer.periodic(Duration(minutes: _syncIntervalMinutes), (_) => unawaited(syncNow()));
  }

  /// Exposed for explicit incremental pulls during manual cloud refresh.
  Future<void> pullNow() async {
    if (_status == SyncStatus.syncing || !LocalDatabase.isInitialized) return;
    try {
      await _pullUpdates();
      onPullCompleted?.call();
    } catch (_) {}
  }

  /// Triggers a 2-way batch sync cycle on demand or on schedule.
  /// Coalesces concurrent callers onto the active sync future so callers that
  /// `await syncEngine.syncNow()` before firing dependent REST calls truly wait
  /// for in-flight outbox pushes to finish on the server.
  Future<void> syncNow() {
    if (_activeSyncFuture != null) {
      _resyncRequested = true;
      return _activeSyncFuture!;
    }
    if (!LocalDatabase.isInitialized) return Future.value();
    final future = _executeSyncNow();
    _activeSyncFuture = future.whenComplete(() {
      _activeSyncFuture = null;
    });
    return _activeSyncFuture!;
  }

  Future<void> _executeSyncNow() async {
    try {
      _status = SyncStatus.syncing;
      notifyListeners();

      do {
        _resyncRequested = false;
        try {
          // 1. Push pending local mutations in batched chunks
          await _pushMutations();

          // 2. Pull incremental updates from cloud (model decoding runs in background isolate)
          await _pullUpdates();

          // 3. Update pending count & clear any prior transient error
          _pendingCount = await OutboxRepository.getPendingCount();
          _lastSyncTime = DateTime.now();
          _lastError = null;
          _status = SyncStatus.idle;
        } catch (e) {
          _lastError = e.toString();
          _status = _isOnline ? SyncStatus.error : SyncStatus.offline;
        }
      } while (_resyncRequested && _isOnline && !_disposed);
    } finally {
      notifyListeners();
    }
  }

  /// Flushes all pending local outbox mutations in sequential 100-item batches (up to 5 batches/tick).
  Future<void> _pushMutations() async {
    for (int pass = 0; pass < 5; pass++) {
      final pending = await OutboxRepository.getPendingMutations(limit: 100);
      if (pending.isEmpty) break;

      final mutationsList = await PlatformHelper.runOffMainThread(
        () => pending.map((m) => m.toSyncPayload()).toList(),
      );

      final response = await apiClient.postJson('/api/v1/sync/push', {
        'deviceId': 'desktop-client',
        'mutations': mutationsList,
      });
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

      if (pending.length < 100 || processed.isEmpty) break;
    }
  }

  /// Pulls newly created/updated cloud records into local SQLite tables.
  /// Watermarks are scoped per `companyId` so switching tenants never skips initial data.
  Future<void> _pullUpdates() async {
    final db = LocalDatabase.instance;
    final activeCompanyId = getCompanyId?.call().trim() ?? '';
    final metadataKey = activeCompanyId.isNotEmpty
        ? 'last_sync_timestamp:$activeCompanyId'
        : 'last_sync_timestamp';

    final metadataRows = await db.query(
      'sync_metadata',
      where: 'key = ?',
      whereArgs: [metadataKey],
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
    String detectedCompanyId = activeCompanyId;

    // Ingest Products (with description & created_at preserved)
    if (response['products'] is List) {
      for (final p in (response['products'] as List).whereType<Map<String, dynamic>>()) {
        final cid = p['companyId']?.toString() ?? detectedCompanyId;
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
            'cost_price': _syncDouble(p['costPrice']),
            'selling_price': _syncDouble(p['sellingPrice']),
            'stock_quantity': _syncInt(p['stockQuantity']),
            'min_threshold': _syncInt(p['minThreshold'], 5),
            'category_id': p['categoryId']?.toString(),
            'category_name': p['category'] is Map
                ? p['category']['name']?.toString()
                : p['category']?.toString(),
            'unit': p['unit']?.toString() ?? 'pcs',
            'tax_rate': _syncDouble(p['taxRate'], 0.10),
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
            'receivables_balance': _syncDouble(c['receivablesBalance']),
            'payables_balance': _syncDouble(c['payablesBalance']),
            'updated_at': c['createdAt']?.toString() ?? DateTime.now().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }

    await batch.commit(noResult: true);

    // Decode & construct complex model graphs off the UI thread via Isolate.run
    final parsed = await PlatformHelper.runOffMainThread(
      () => _parsePullModelsOffThread(response, detectedCompanyId),
    );
    final resolvedCid = parsed.companyId;

    if (parsed.accounts.isNotEmpty && resolvedCid.isNotEmpty) {
      await LocalRepository.saveAccounts(parsed.accounts, resolvedCid);
    }
    if (parsed.journals.isNotEmpty && resolvedCid.isNotEmpty) {
      final outboxEmpty = await OutboxRepository.getPendingCount() == 0;
      await LocalRepository.saveJournalEntries(
        parsed.journals,
        resolvedCid,
        pruneLocalPlaceholders: outboxEmpty,
      );
    }
    if (parsed.expenses.isNotEmpty && resolvedCid.isNotEmpty) {
      await LocalRepository.saveExpenses(parsed.expenses, resolvedCid);
    }

    // Ingest Sales
    if (response['sales'] is List) {
      final rawSales = (response['sales'] as List).whereType<Map<String, dynamic>>().toList();
      if (rawSales.isNotEmpty) {
        final cid = rawSales.first['companyId']?.toString() ?? resolvedCid;
        if (cid.isNotEmpty) {
          await LocalRepository.saveCloudSales(rawSales, cid);
        }
      }
    }

    if (resolvedCid.isNotEmpty) {
      if (parsed.expenseCategories.isNotEmpty) {
        await LocalRepository.saveExpenseCategories(parsed.expenseCategories, resolvedCid);
      }
      if (parsed.recurringExpenses.isNotEmpty) {
        await LocalRepository.saveRecurringExpenses(parsed.recurringExpenses, resolvedCid);
      }
      if (parsed.members.isNotEmpty) {
        await LocalRepository.saveMembers(parsed.members, resolvedCid);
      }
      if (parsed.roles.isNotEmpty) {
        await LocalRepository.saveRoles(parsed.roles, resolvedCid);
      }
      if (parsed.activityLogs.isNotEmpty) {
        await LocalRepository.saveActivityLogs(parsed.activityLogs, resolvedCid);
      }
      if (parsed.stockMovements.isNotEmpty) {
        await LocalRepository.saveStockMovements(parsed.stockMovements, resolvedCid);
      }
      if (parsed.invoices.isNotEmpty) {
        await LocalRepository.saveInvoices(parsed.invoices, resolvedCid);
      }
      if (parsed.creditNotes.isNotEmpty) {
        await LocalRepository.saveCreditNotes(parsed.creditNotes, resolvedCid);
      }
      if (parsed.estimates.isNotEmpty) {
        await LocalRepository.saveEstimates(parsed.estimates, resolvedCid);
      }
      if (parsed.deliveryNotes.isNotEmpty) {
        await LocalRepository.saveDeliveryNotes(parsed.deliveryNotes, resolvedCid);
      }
      if (parsed.receiptVouchers.isNotEmpty) {
        await LocalRepository.saveReceiptVouchers(parsed.receiptVouchers, resolvedCid);
      }
      if (parsed.paymentVouchers.isNotEmpty) {
        await LocalRepository.savePaymentVouchers(parsed.paymentVouchers, resolvedCid);
      }
      if (parsed.purchaseBills.isNotEmpty) {
        await LocalRepository.savePurchases(parsed.purchaseBills, resolvedCid);
      }
      if (parsed.purchaseOrders.isNotEmpty) {
        await LocalRepository.savePurchaseOrders(parsed.purchaseOrders, resolvedCid);
      }
      if (parsed.vendorCredits.isNotEmpty) {
        await LocalRepository.saveVendorCredits(parsed.vendorCredits, resolvedCid);
      }
      if (parsed.bankReconciliations.isNotEmpty) {
        await LocalRepository.saveBankReconciliations(parsed.bankReconciliations, resolvedCid);
      }
    }

    // Record server time as per-company sync watermark
    if (response['serverTime'] != null) {
      final writeKey = resolvedCid.isNotEmpty ? 'last_sync_timestamp:$resolvedCid' : metadataKey;
      await db.insert(
        'sync_metadata',
        {
          'key': writeKey,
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
