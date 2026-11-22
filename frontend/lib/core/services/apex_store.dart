import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../config/platform_helper.dart';
import '../database/local_database.dart';
import '../database/local_repository.dart';
import '../database/outbox_repository.dart';
import '../models/apex_models.dart';
import '../network/api_client.dart';
import '../sync/data_refresh_notifier.dart';
import '../sync/sync_engine.dart';
import 'auth_service.dart';
import 'update_service.dart';

class AppNotificationItem {
  final String key;
  final String title;
  final String subtitle;
  final String timeLabel;
  final String kind; // 'reminder' | 'low_stock' | 'overdue_invoice'
  final String targetModule;

  const AppNotificationItem({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.timeLabel,
    required this.kind,
    required this.targetModule,
  });
}

/// Central live data store connecting every Flutter module directly to Fastify + PostgreSQL.
/// Contains zero mock/demo fixtures; all records originate from authenticated API calls.
class ApexStore extends ChangeNotifier {
  final ApiClient apiClient;
  final AuthService authService;
  final UpdateService updateService;

  bool _isLoading = false;
  String? _lastError;

  // Active company operational state
  OwnerDashboardSummary dashboardSummary = OwnerDashboardSummary();
  List<ProductModel> products = [];
  List<ProductCategoryModel> productCategories = [];
  List<SupplierModel> suppliers = [];
  List<StockMovementModel> stockMovements = [];
  List<AccountModel> chartOfAccounts = [];
  List<JournalEntryModel> journalEntries = [];
  List<InvoiceModel> invoices = [];
  List<CustomerModel> customers = [];
  List<PurchaseBillModel> purchaseBills = [];
  List<ExpenseModel> expenses = [];
  List<ExpenseCategoryModel> expenseCategories = [];
  List<RecurringExpenseModel> recurringExpenses = [];
  List<MemberModel> members = [];
  List<RoleModel> roles = [];
  List<PermissionCategory> permissionCatalog = [];
  List<ActivityLogModel> activityLogs = [];
  List<Map<String, dynamic>> posSales = [];

  String? activePosSessionId;
  double activePosOpeningFloat = 0.0;
  String posReceiptsFolder = '';
  final Set<String> _dismissedNotificationKeys = {};
  late final SyncEngine syncEngine;

  ApexStore({
    required this.apiClient,
    required this.authService,
    required this.updateService,
    SyncEngine? syncEngine,
  }) {
    this.syncEngine = syncEngine ?? SyncEngine(apiClient: apiClient, autoStart: false);
  }

  bool get isLoading => _isLoading;
  String? get lastError => _lastError;

  /// Live notifications derived strictly from database products (`remindAt`, `isLowStock`) and overdue invoices.
  List<AppNotificationItem> get liveNotifications {
    final items = <AppNotificationItem>[];
    final now = DateTime.now();

    for (final p in products) {
      if (p.isReminderDue && p.remindAt != null) {
        final dateLabel = DateFormat('dd MMM yyyy').format(p.remindAt!);
        items.add(AppNotificationItem(
          key: 'reminder-${p.id}-$dateLabel',
          title: 'Buy Reminder: ${p.name}',
          subtitle: 'SKU ${p.sku} reminder reached ($dateLabel). On hand: ${p.stockQuantity} ${p.unit}.',
          timeLabel: 'Due $dateLabel',
          kind: 'reminder',
          targetModule: 'inventory',
        ));
      }
      if (p.isLowStock) {
        items.add(AppNotificationItem(
          key: 'lowstock-${p.id}-${p.stockQuantity}',
          title: 'Low Stock Alert: ${p.name}',
          subtitle: 'Only ${p.stockQuantity} ${p.unit} remaining (threshold: ${p.reorderThreshold}).',
          timeLabel: 'SKU ${p.sku}',
          kind: 'low_stock',
          targetModule: 'inventory',
        ));
      }
    }

    for (final inv in invoices) {
      final isOverdue = inv.balanceDue > 0 &&
          (inv.status.toUpperCase() == 'OVERDUE' || inv.dueDate.isBefore(now));
      if (isOverdue) {
        final days = now.difference(inv.dueDate).inDays;
        items.add(AppNotificationItem(
          key: 'overdue-${inv.id}',
          title: 'Invoice Overdue: ${inv.invoiceNumber}',
          subtitle: '${inv.customerName} — BHD ${inv.balanceDue.toStringAsFixed(3)} due.',
          timeLabel: days > 0 ? '${days}d overdue' : 'Due today',
          kind: 'overdue_invoice',
          targetModule: 'invoicing',
        ));
      }
    }

    return items;
  }

  int get unreadNotificationCount =>
      liveNotifications.where((n) => !_dismissedNotificationKeys.contains(n.key)).length;

  void markAllNotificationsRead() {
    for (final n in liveNotifications) {
      _dismissedNotificationKeys.add(n.key);
    }
    notifyListeners();
  }

  bool canEditRecord(DateTime createdAt, {String? adminOverridePermission}) {
    if (adminOverridePermission != null && authService.hasPermission(adminOverridePermission)) {
      return true;
    }
    return DateTime.now().difference(createdAt).inMinutes < 30;
  }

  /// Instant offline hydration from local SQLite database (sub-10ms response).
  Future<void> hydrateFromLocalStorage(String companyId) async {
    if (!LocalDatabase.isInitialized || companyId.isEmpty) return;
    try {
      final localProds = await LocalRepository.loadProducts(companyId);
      final localCats = await LocalRepository.loadCategories(companyId);
      final localCusts = await LocalRepository.loadCustomers(companyId);
      final localInvs = await LocalRepository.loadInvoices(companyId);
      final localExps = await LocalRepository.loadExpenses(companyId);
      final localAccs = await LocalRepository.loadAccounts(companyId);
      final localJournals = await LocalRepository.loadJournalEntries(companyId);
      final localPurchases = await LocalRepository.loadPurchases(companyId);

      if (localProds.isNotEmpty) products = localProds;
      if (localCats.isNotEmpty) productCategories = localCats;
      if (localCusts.isNotEmpty) customers = localCusts;
      if (localInvs.isNotEmpty) invoices = localInvs;
      if (localExps.isNotEmpty) expenses = localExps;
      if (localAccs.isNotEmpty) chartOfAccounts = localAccs;
      if (localJournals.isNotEmpty) journalEntries = localJournals;
      if (localPurchases.isNotEmpty) purchaseBills = localPurchases;

      notifyListeners();
    } catch (e) {
      debugPrint('Local SQLite hydration note: $e');
    }
  }

  /// Load initial workspace snapshot cleanly across authorized modules.
  Future<void> refreshAll({String timeframe = 'this_month'}) async {
    if (!authService.isAuthenticated) return;
    final companyId = authService.currentCompany?.id ?? '';
    if (companyId.isNotEmpty) {
      await hydrateFromLocalStorage(companyId);
    }

    final hasLocalData = products.isNotEmpty || invoices.isNotEmpty || customers.isNotEmpty;
    if (!hasLocalData) {
      _isLoading = true;
      _lastError = null;
      notifyListeners();
    }

    try {
      final syncFuture = Future.wait([
        loadDashboard(timeframe: timeframe),
        loadProductsAndInventory(),
        loadAccounting(),
        loadInvoicingAndCustomers(),
        loadPurchases(),
        loadExpenses(),
        loadTeamAndRbac(),
        loadAuditLogs(),
      ]);

      if (hasLocalData) {
        // Run cloud sync in background so local data is immediately usable with zero startup freeze
        unawaited(syncFuture);
      } else {
        await syncFuture;
      }
    } catch (e) {
      _lastError = e.toString();
    } finally {
      if (!hasLocalData) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  void clearWorkspace() {
    dashboardSummary = OwnerDashboardSummary();
    products = [];
    productCategories = [];
    suppliers = [];
    stockMovements = [];
    chartOfAccounts = [];
    journalEntries = [];
    invoices = [];
    customers = [];
    purchaseBills = [];
    expenses = [];
    expenseCategories = [];
    recurringExpenses = [];
    members = [];
    roles = [];
    permissionCatalog = [];
    activityLogs = [];
    posSales = [];
    activePosSessionId = null;
    activePosOpeningFloat = 0.0;
    updateService.setActiveShiftState(false);
    notifyListeners();
  }

  Future<T?> _safeFetch<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (_) {
      return null;
    }
  }

  Future<void> loadDashboard({String timeframe = 'this_month'}) async {
    final res = await _safeFetch(
      () => apiClient.getJson('/api/v1/analytics/owner-dashboard', query: {'timeframe': timeframe}),
    );
    if (res != null) {
      dashboardSummary = OwnerDashboardSummary.fromJson(res);
      notifyListeners();
    }
  }

  Future<void> loadProductsAndInventory() async {
    final results = await Future.wait([
      _safeFetch(() => apiClient.getJson('/api/v1/products')),
      _safeFetch(() => apiClient.getJson('/api/v1/inventory/categories')),
      _safeFetch(() => apiClient.getJson('/api/v1/suppliers')),
      _safeFetch(() => apiClient.getJson('/api/v1/inventory/movements')),
    ]);

    if (results[0]?['products'] is List) {
      products = (results[0]!['products'] as List)
          .whereType<Map<String, dynamic>>()
          .map(ProductModel.fromJson)
          .toList();
    }
    if (results[1]?['categories'] is List) {
      productCategories = (results[1]!['categories'] as List)
          .whereType<Map<String, dynamic>>()
          .map(ProductCategoryModel.fromJson)
          .toList();
    }
    if (results[2]?['suppliers'] is List) {
      suppliers = (results[2]!['suppliers'] as List)
          .whereType<Map<String, dynamic>>()
          .map(SupplierModel.fromJson)
          .toList();
    }
    if (results[3]?['movements'] is List) {
      stockMovements = (results[3]!['movements'] as List)
          .whereType<Map<String, dynamic>>()
          .map(StockMovementModel.fromJson)
          .toList();
    }
    final compId = authService.currentCompany?.id ?? '';
    if (compId.isNotEmpty && products.isNotEmpty) {
      unawaited(LocalRepository.saveProducts(products, compId));
      unawaited(LocalRepository.saveCategories(productCategories, compId));
    }
    notifyListeners();
  }

  Future<void> loadAccounting() async {
    final compId = authService.currentCompany?.id ?? '';
    if (compId.isNotEmpty) {
      final localAccs = await LocalRepository.loadAccounts(compId);
      final localJournals = await LocalRepository.loadJournalEntries(compId);
      if (localAccs.isNotEmpty) chartOfAccounts = localAccs;
      if (localJournals.isNotEmpty) journalEntries = localJournals;
      if (localAccs.isNotEmpty || localJournals.isNotEmpty) notifyListeners();
    }

    final results = await Future.wait([
      _safeFetch(() => apiClient.getJson('/api/v1/accounting/accounts')),
      _safeFetch(() => apiClient.getJson('/api/v1/accounting/journals')),
    ]);

    bool updated = false;
    if (results[0]?['accounts'] is List) {
      chartOfAccounts = (results[0]!['accounts'] as List)
          .whereType<Map<String, dynamic>>()
          .map(AccountModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.saveAccounts(chartOfAccounts, compId));
      updated = true;
    }
    if (results[1]?['entries'] is List) {
      journalEntries = (results[1]!['entries'] as List)
          .whereType<Map<String, dynamic>>()
          .map(JournalEntryModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.saveJournalEntries(journalEntries, compId));
      updated = true;
    } else if (results[1]?['journals'] is List) {
      journalEntries = (results[1]!['journals'] as List)
          .whereType<Map<String, dynamic>>()
          .map(JournalEntryModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.saveJournalEntries(journalEntries, compId));
      updated = true;
    }
    if (updated) notifyListeners();
  }

  Future<void> loadInvoicingAndCustomers() async {
    final results = await Future.wait([
      _safeFetch(() => apiClient.getJson('/api/v1/invoices')),
      _safeFetch(() => apiClient.getJson('/api/v1/customers')),
    ]);
    if (results[0]?['invoices'] is List) {
      invoices = (results[0]!['invoices'] as List)
          .whereType<Map<String, dynamic>>()
          .map(InvoiceModel.fromJson)
          .toList();
    }
    if (results[1]?['customers'] is List) {
      customers = (results[1]!['customers'] as List)
          .whereType<Map<String, dynamic>>()
          .map(CustomerModel.fromJson)
          .toList();
    }
    final compId = authService.currentCompany?.id ?? '';
    if (compId.isNotEmpty) {
      if (invoices.isNotEmpty) unawaited(LocalRepository.saveInvoices(invoices, compId));
      if (customers.isNotEmpty) unawaited(LocalRepository.saveCustomers(customers, compId));
    }
    notifyListeners();
  }

  Future<void> loadPurchases() async {
    final compId = authService.currentCompany?.id ?? '';
    if (compId.isNotEmpty && purchaseBills.isEmpty) {
      final localPurchases = await LocalRepository.loadPurchases(compId);
      if (localPurchases.isNotEmpty) {
        purchaseBills = localPurchases;
        notifyListeners();
      }
    }

    final res = await _safeFetch(() => apiClient.getJson('/api/v1/purchases'));
    if (res?['bills'] is List) {
      purchaseBills = (res!['bills'] as List)
          .whereType<Map<String, dynamic>>()
          .map(PurchaseBillModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.savePurchases(purchaseBills, compId));
      notifyListeners();
    }
  }

  Future<void> loadExpenses() async {
    final compId = authService.currentCompany?.id ?? '';
    if (compId.isNotEmpty && expenses.isEmpty) {
      final localExps = await LocalRepository.loadExpenses(compId);
      if (localExps.isNotEmpty) {
        expenses = localExps;
        notifyListeners();
      }
    }

    final results = await Future.wait([
      _safeFetch(() => apiClient.getJson('/api/v1/expenses')),
      _safeFetch(() => apiClient.getJson('/api/v1/expenses/categories')),
      _safeFetch(() => apiClient.getJson('/api/v1/expenses/recurring')),
    ]);

    if (results[0]?['expenses'] is List) {
      expenses = (results[0]!['expenses'] as List)
          .whereType<Map<String, dynamic>>()
          .map(ExpenseModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.saveExpenses(expenses, compId));
    }
    if (results[1]?['categories'] is List) {
      expenseCategories = (results[1]!['categories'] as List)
          .whereType<Map<String, dynamic>>()
          .map(ExpenseCategoryModel.fromJson)
          .toList();
    }
    if (results[2]?['recurringExpenses'] is List) {
      recurringExpenses = (results[2]!['recurringExpenses'] as List)
          .whereType<Map<String, dynamic>>()
          .map(RecurringExpenseModel.fromJson)
          .toList();
    } else if (results[2]?['recurring'] is List) {
      recurringExpenses = (results[2]!['recurring'] as List)
          .whereType<Map<String, dynamic>>()
          .map(RecurringExpenseModel.fromJson)
          .toList();
    }
    if (compId.isNotEmpty && expenses.isNotEmpty) {
      unawaited(LocalRepository.saveExpenses(expenses, compId));
    }
    notifyListeners();
  }

  Future<void> loadTeamAndRbac() async {
    final results = await Future.wait([
      _safeFetch(() => apiClient.getJson('/api/v1/members')),
      _safeFetch(() => apiClient.getJson('/api/v1/roles')),
      _safeFetch(() => apiClient.getJson('/api/v1/permissions')),
    ]);

    if (results[0]?['members'] is List) {
      members = (results[0]!['members'] as List)
          .whereType<Map<String, dynamic>>()
          .map(MemberModel.fromJson)
          .toList();
    }
    if (results[1]?['roles'] is List) {
      roles = (results[1]!['roles'] as List)
          .whereType<Map<String, dynamic>>()
          .map(RoleModel.fromJson)
          .toList();
    }

    final rawPerms = results[2]?['permissions'] ?? results[2]?['grouped'];
    if (rawPerms is Map) {
      final cats = <PermissionCategory>[];
      rawPerms.forEach((catKey, listVal) {
        if (listVal is List) {
          cats.add(
            PermissionCategory(
              key: catKey.toString().toLowerCase(),
              title: catKey.toString(),
              items: listVal
                  .whereType<Map<String, dynamic>>()
                  .map(PermissionItem.fromJson)
                  .toList(),
            ),
          );
        }
      });
      permissionCatalog = cats;
    } else if (rawPerms is List) {
      final Map<String, List<PermissionItem>> grouped = {};
      for (final p in rawPerms.whereType<Map<String, dynamic>>()) {
        final cat = p['category']?.toString() ?? 'General';
        grouped.putIfAbsent(cat, () => []).add(PermissionItem.fromJson(p));
      }
      permissionCatalog = grouped.entries
          .map((e) => PermissionCategory(key: e.key.toLowerCase(), title: e.key, items: e.value))
          .toList();
    }
    notifyListeners();
  }

  Future<void> loadAuditLogs() async {
    final res = await _safeFetch(() => apiClient.getJson('/api/v1/audit/logs', query: {'limit': '100'}));
    if (res?['logs'] is List) {
      activityLogs = (res!['logs'] as List)
          .whereType<Map<String, dynamic>>()
          .map(ActivityLogModel.fromJson)
          .toList();
      notifyListeners();
    }
  }

  Future<void> loadPosSales() async {
    final res = await _safeFetch(() => apiClient.getJson('/api/v1/pos/sales'));
    if (res?['sales'] is List) {
      posSales = (res!['sales'] as List).whereType<Map<String, dynamic>>().toList();
      notifyListeners();
    } else {
      final companyId = authService.currentCompany?.id ?? '';
      if (LocalDatabase.isInitialized && companyId.isNotEmpty && posSales.isEmpty) {
        final local = await LocalRepository.loadSales(companyId);
        if (local.isNotEmpty) {
          posSales = local;
          notifyListeners();
        }
      }
    }
  }

  // =========================================================================
  // MUTATIONS (POS, Inventory, Accounting, Invoicing, Purchases, Expenses, RBAC)
  // =========================================================================

  Future<({bool success, String message})> openPosShift(double openingFloat) async {
    try {
      final res = await apiClient.postJson('/api/v1/pos/sessions/open', {
        'openingFloat': openingFloat,
      });
      final session = res['session'] as Map<String, dynamic>?;
      activePosSessionId = session?['id']?.toString();
      activePosOpeningFloat = openingFloat;
      updateService.setActiveShiftState(activePosSessionId != null);
      notifyListeners();
      return (success: true, message: 'POS register shift opened.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message, Map<String, dynamic>? reconciliation})> closePosShift(
    double closingCash,
  ) async {
    if (activePosSessionId == null) {
      return (success: false, message: 'No active register shift open.', reconciliation: null);
    }
    try {
      final res = await apiClient.postJson(
        '/api/v1/pos/sessions/$activePosSessionId/close',
        {'closingCash': closingCash},
      );
      activePosSessionId = null;
      activePosOpeningFloat = 0.0;
      updateService.setActiveShiftState(false);
      await Future.wait([loadDashboard(), loadAccounting()]);
      notifyListeners();
      return (success: true, message: 'Register shift closed & reconciled.', reconciliation: res);
    } on ApiException catch (e) {
      return (success: false, message: e.message, reconciliation: null);
    }
  }

  Future<String> ensureDefaultReceiptsFolder() async {
    if (posReceiptsFolder.isNotEmpty) return posReceiptsFolder;
    final saved = await authService.tokenStore.readReceiptsFolder();
    if (saved != null && saved.trim().isNotEmpty) {
      posReceiptsFolder = saved.trim();
      return posReceiptsFolder;
    }
    posReceiptsFolder = await PlatformHelper.getDefaultReceiptsFolder();
    return posReceiptsFolder;
  }

  Future<void> setPosReceiptsFolder(String path) async {
    posReceiptsFolder = path.trim();
    await authService.tokenStore.saveReceiptsFolder(posReceiptsFolder);
    notifyListeners();
  }

  Future<({bool success, String message, Map<String, dynamic>? sale})> checkoutPos({
    required List<CartItemModel> items,
    required List<Map<String, dynamic>> payments,
    String? customerId,
    double discountTotal = 0.0,
  }) async {
    final companyId = authService.currentCompany?.id ?? '';

    // Compute totals
    final subtotal = items.fold(0.0, (sum, i) => sum + i.lineTotal);
    final taxTotal = items.fold(0.0, (sum, i) => sum + (i.lineTotal * i.product.taxRate));
    final total = (subtotal + taxTotal - discountTotal).clamp(0.0, 99999999.0);
    final paymentSummary = payments.map((p) => p['method']?.toString() ?? 'CASH').join(', ');

    // -----------------------------------------------------------------------
    // PATH 1: LOCAL-FIRST ZERO-LAG EXECUTION (< 5ms on SQLite WAL)
    // -----------------------------------------------------------------------
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      try {
        final saleId = 'sale_${DateTime.now().microsecondsSinceEpoch}';
        final outboxId = '00000000-0000-0000-0000-${DateTime.now().millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0')}';
        final receiptNumber = await LocalRepository.generateNextReceiptNumber(companyId);

        final salePayload = {
          if (activePosSessionId != null) 'sessionId': activePosSessionId,
          if (customerId != null && customerId.isNotEmpty) 'customerId': customerId,
          'items': items
              .map((c) => {
                    'productId': c.product.id,
                    'quantity': c.quantity,
                    'discount': c.discount,
                  })
              .toList(),
          'payments': payments,
          'discountTotal': discountTotal,
          'receiptNumber': receiptNumber,
        };

        // 1. Atomic commit to local SQLite (Sales, Lines, Inventory Relief, and Outbox Queue)
        final db = LocalDatabase.instance;
        await db.transaction((txn) async {
          await LocalRepository.saveSaleRecord(
            companyId: companyId,
            saleId: saleId,
            receiptNumber: receiptNumber,
            cashierId: authService.currentUser?.id ?? 'cashier',
            cashierName: authService.currentUser?.fullName ?? 'Cashier',
            customerId: customerId,
            subtotal: subtotal,
            taxTotal: taxTotal,
            total: total,
            paymentMethod: paymentSummary,
            items: items,
            executor: txn,
          );

          await OutboxRepository.enqueue(
            id: outboxId,
            companyId: companyId,
            entityType: 'SALE',
            action: 'CREATE',
            entityId: saleId,
            payload: salePayload,
            executor: txn,
          );
        });

        // 2. Immediate in-memory product stock deduction so POS UI catalog updates instantaneously
        for (final cartItem in items) {
          final idx = products.indexWhere((p) => p.id == cartItem.product.id);
          if (idx >= 0) {
            final current = products[idx];
            products[idx] = ProductModel(
              id: current.id,
              name: current.name,
              sku: current.sku,
              barcode: current.barcode,
              category: current.category,
              categoryId: current.categoryId,
              purchaseCost: current.purchaseCost,
              sellingPrice: current.sellingPrice,
              stockQuantity: (current.stockQuantity - cartItem.quantity).clamp(0, 9999999),
              reorderThreshold: current.reorderThreshold,
              unit: current.unit,
              taxRate: current.taxRate,
              remindAt: current.remindAt,
              createdAt: current.createdAt,
            );
          }
        }

        // 3. Prepend to active session sales list
        final saleResult = {
          'id': saleId,
          'saleId': saleId,
          'receiptNumber': receiptNumber,
          'saleNumber': receiptNumber,
          'subtotal': subtotal,
          'taxTotal': taxTotal,
          'total': total,
          'status': 'COMPLETED',
          'payments': payments,
          'createdAt': DateTime.now().toIso8601String(),
          'items': items
              .map((i) => {
                    'productId': i.product.id,
                    'name': i.product.name,
                    'quantity': i.quantity,
                    'unitPrice': i.product.sellingPrice,
                    'lineTotal': i.lineTotal,
                  })
              .toList(),
          'isOffline': !syncEngine.isOnline,
        };
        posSales.insert(0, saleResult);
        notifyListeners();

        // 4. Background Sync & Reporting (Fire-and-Forget, NEVER blocks POS modal or cashier)
        unawaited(() async {
          try {
            await syncEngine.syncNow();
            await Future.wait([
              loadDashboard(),
              loadAccounting(),
              loadInvoicingAndCustomers(),
              loadPosSales(),
            ]);
          } catch (syncErr) {
            debugPrint('Background POS sync note (will auto-retry): $syncErr');
          }
        }());

        return (
          success: true,
          message: 'Sale $receiptNumber completed.',
          sale: saleResult,
        );
      } catch (localDbErr) {
        debugPrint('Local SQLite POS write error: $localDbErr, falling back to network.');
      }
    }

    // -----------------------------------------------------------------------
    // PATH 2: FALLBACK TO REMOTE API (When SQLite not available, e.g. Web)
    // -----------------------------------------------------------------------
    try {
      final idempotencyKey = 'pos_${DateTime.now().microsecondsSinceEpoch}_${items.length}';
      final res = await apiClient.postJson(
        '/api/v1/pos/checkout',
        {
          if (activePosSessionId != null) 'sessionId': activePosSessionId,
          if (customerId != null && customerId.isNotEmpty) 'customerId': customerId,
          'items': items
              .map((c) => {
                    'productId': c.product.id,
                    'quantity': c.quantity,
                    'discount': c.discount,
                  })
              .toList(),
          'payments': payments,
          'discountTotal': discountTotal,
        },
        extraHeaders: {'idempotency-key': idempotencyKey},
      );

      // Deduct memory stock
      for (final cartItem in items) {
        final idx = products.indexWhere((p) => p.id == cartItem.product.id);
        if (idx >= 0) {
          final current = products[idx];
          products[idx] = ProductModel(
            id: current.id,
            name: current.name,
            sku: current.sku,
            barcode: current.barcode,
            category: current.category,
            categoryId: current.categoryId,
            purchaseCost: current.purchaseCost,
            sellingPrice: current.sellingPrice,
            stockQuantity: (current.stockQuantity - cartItem.quantity).clamp(0, 9999999),
            reorderThreshold: current.reorderThreshold,
            unit: current.unit,
            taxRate: current.taxRate,
            remindAt: current.remindAt,
            createdAt: current.createdAt,
          );
        }
      }
      notifyListeners();

      // Background refresh (do NOT await on cashier flow)
      unawaited(Future.wait([
        loadInvoicingAndCustomers(),
        loadAccounting(),
        loadDashboard(),
        loadPosSales(),
      ]));

      return (
        success: true,
        message: 'Sale ${res['saleNumber'] ?? res['receiptNumber'] ?? ''} completed.',
        sale: res,
      );
    } catch (e) {
      return (
        success: false,
        message: e is ApiException ? e.message : 'Network connection unavailable.',
        sale: null,
      );
    }
  }

  void _upsertProductLocally(Map<String, dynamic> raw) {
    final updated = ProductModel.fromJson(raw);
    final idx = products.indexWhere((p) => p.id == updated.id);
    if (idx >= 0) {
      products[idx] = updated;
    } else {
      products.add(updated);
      products.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
  }

  void _upsertMovementLocally(Map<String, dynamic> raw, {bool isEdit = false}) {
    final mov = StockMovementModel.fromJson(raw);
    final idx = stockMovements.indexWhere((m) => m.id == mov.id);
    if (idx >= 0) {
      stockMovements[idx] = mov;
    } else if (!isEdit) {
      stockMovements.insert(0, mov);
    }
  }

  Future<({bool success, String message, ProductCategoryModel? category})> createCategory(
    String name, {
    String? parentId,
  }) async {
    final trimmed = name.trim();
    final tempId = 'temp_cat_${DateTime.now().millisecondsSinceEpoch}';
    final optimisticCategory = ProductCategoryModel(
      id: tempId,
      name: trimmed,
      parentId: parentId,
    );
    productCategories.add(optimisticCategory);
    productCategories.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    notifyListeners();

    try {
      final res = await apiClient.postJson('/api/v1/inventory/categories', {
        'name': trimmed,
        if (parentId != null && parentId.isNotEmpty) 'parentId': parentId,
      });
      ProductCategoryModel? created;
      if (res['category'] is Map<String, dynamic>) {
        created = ProductCategoryModel.fromJson(res['category'] as Map<String, dynamic>);
        final idx = productCategories.indexWhere((c) => c.id == tempId);
        if (idx >= 0) {
          productCategories[idx] = created;
        } else {
          productCategories.add(created);
        }
        productCategories.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        notifyListeners();
      }
      return (success: true, message: 'Category "$trimmed" created.', category: created ?? optimisticCategory);
    } on ApiException catch (e) {
      productCategories.removeWhere((c) => c.id == tempId);
      notifyListeners();
      return (success: false, message: e.message, category: null);
    }
  }

  Future<({bool success, String message})> createProduct(Map<String, dynamic> body) async {
    try {
      final res = await apiClient.postJson('/api/v1/products', body);
      if (res['product'] is Map<String, dynamic>) {
        _upsertProductLocally(res['product'] as Map<String, dynamic>);
      }
      if (res['movement'] is Map<String, dynamic>) {
        _upsertMovementLocally(res['movement'] as Map<String, dynamic>);
      }
      notifyListeners();
      await Future.wait([loadProductsAndInventory(), loadAccounting()]);
      return (success: true, message: 'Product added.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateProduct(String id, Map<String, dynamic> body) async {
    try {
      final res = await apiClient.patchJson('/api/v1/products/$id', body);
      if (res['product'] is Map<String, dynamic>) {
        _upsertProductLocally(res['product'] as Map<String, dynamic>);
      }
      notifyListeners();
      return (success: true, message: 'Product updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> logUnifiedStockMovement(Map<String, dynamic> body) async {
    try {
      final res = await apiClient.postJson('/api/v1/inventory/stock-log', body);
      if (res['product'] is Map<String, dynamic>) {
        _upsertProductLocally(res['product'] as Map<String, dynamic>);
      }
      if (res['movement'] is Map<String, dynamic>) {
        _upsertMovementLocally(res['movement'] as Map<String, dynamic>);
      }
      notifyListeners();
      // Sync suppliers, categories & ledger accounts cleanly in parallel
      await Future.wait([loadProductsAndInventory(), loadAccounting()]);
      final jeNum = (res['movement'] is Map)
          ? (res['movement'] as Map)['journalEntryNumber']?.toString()
          : null;
      return (
        success: true,
        message: jeNum != null && jeNum.isNotEmpty
            ? 'Stock logged and posted to Ledger ($jeNum).'
            : 'Stock logged and updated.',
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> editStockMovement(
    String movementId,
    Map<String, dynamic> body,
  ) async {
    try {
      final res = await apiClient.patchJson('/api/v1/inventory/movements/$movementId', body);
      if (res['product'] is Map<String, dynamic>) {
        _upsertProductLocally(res['product'] as Map<String, dynamic>);
      }
      if (res['movement'] is Map<String, dynamic>) {
        _upsertMovementLocally(res['movement'] as Map<String, dynamic>, isEdit: true);
      }
      notifyListeners();
      await loadAccounting();
      return (success: true, message: 'Stock movement and ledger entry updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> deleteStockMovement(String movementId) async {
    try {
      final res = await apiClient.deleteJson('/api/v1/inventory/movements/$movementId');
      if (res['product'] is Map<String, dynamic>) {
        _upsertProductLocally(res['product'] as Map<String, dynamic>);
      }
      stockMovements.removeWhere((m) => m.id == movementId);
      notifyListeners();
      await loadAccounting();
      final revNum = res['reversalEntryNumber']?.toString();
      return (
        success: true,
        message: revNum != null && revNum.isNotEmpty
            ? 'Stock movement deleted and reversed ($revNum).'
            : 'Stock movement deleted and stock restored.',
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({String? fileName, String? fileData})> getStockMovementReceipt(String movementId) async {
    final res = await apiClient.getJson('/api/v1/inventory/movements/$movementId/receipt');
    final rec = res['receipt'] is Map ? res['receipt'] as Map<String, dynamic> : const <String, dynamic>{};
    return (
      fileName: rec['receiptFileName']?.toString(),
      fileData: rec['receiptFileData']?.toString(),
    );
  }

  Future<({bool success, String message})> adjustStock({
    required String productId,
    required int newQuantity,
    required String reason,
    String? note,
  }) async {
    try {
      final res = await apiClient.postJson('/api/v1/inventory/adjust', {
        'productId': productId,
        'newQuantity': newQuantity,
        'reason': reason,
        if (note != null && note.isNotEmpty) 'note': note,
      });
      if (res['product'] is Map<String, dynamic>) {
        _upsertProductLocally(res['product'] as Map<String, dynamic>);
      }
      if (res['movement'] is Map<String, dynamic>) {
        _upsertMovementLocally(res['movement'] as Map<String, dynamic>);
      }
      notifyListeners();
      await loadAccounting();
      return (success: true, message: 'Inventory adjusted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> recordPurchaseReceipt(Map<String, dynamic> body) async {
    try {
      final res = await apiClient.postJson('/api/v1/inventory/purchase-receipt', body);
      if (res['product'] is Map<String, dynamic>) {
        _upsertProductLocally(res['product'] as Map<String, dynamic>);
      }
      if (res['movement'] is Map<String, dynamic>) {
        _upsertMovementLocally(res['movement'] as Map<String, dynamic>);
      }
      notifyListeners();
      await Future.wait([loadProductsAndInventory(), loadAccounting()]);
      return (success: true, message: 'Stock receipt recorded & posted to ledger.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> createSupplier(Map<String, dynamic> body) async {
    try {
      await apiClient.postJson('/api/v1/suppliers', body);
      await loadProductsAndInventory();
      return (success: true, message: 'Supplier saved.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> createAccount(Map<String, dynamic> body) async {
    try {
      await apiClient.postJson('/api/v1/accounting/accounts', body);
      await Future.wait([loadAccounting(), loadDashboard()]);
      return (success: true, message: 'Ledger account created.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateAccount(
      String id, Map<String, dynamic> body) async {
    try {
      await apiClient.patchJson('/api/v1/accounting/accounts/$id', body);
      await Future.wait([loadAccounting(), loadDashboard()]);
      return (success: true, message: 'Ledger account updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> deleteAccount(String id) async {
    try {
      await apiClient.deleteJson('/api/v1/accounting/accounts/$id');
      await Future.wait([loadAccounting(), loadDashboard()]);
      return (success: true, message: 'Ledger account deleted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> postManualJournal(Map<String, dynamic> body) async {
    try {
      await apiClient.postJson('/api/v1/accounting/journals/manual', body);
      await Future.wait([loadAccounting(), loadDashboard()]);
      return (success: true, message: 'Journal entry posted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> editJournal(
      String id, Map<String, dynamic> body) async {
    try {
      await apiClient.patchJson('/api/v1/accounting/journals/$id', body);
      await Future.wait([loadAccounting(), loadDashboard()]);
      return (success: true, message: 'Journal entry updated with audit log.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> reverseJournal(String id, String reason) async {
    try {
      await apiClient.postJson('/api/v1/accounting/journals/$id/reverse', {'reason': reason});
      await Future.wait([loadAccounting(), loadDashboard()]);
      return (success: true, message: 'Journal entry reversed.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> transferLiquidity({
    required String fromCode,
    required String toCode,
    required double amount,
    String? description,
  }) async {
    try {
      await apiClient.postJson('/api/v1/accounting/transfers', {
        'fromAccountCode': fromCode,
        'toAccountCode': toCode,
        'amount': amount,
        if (description != null && description.isNotEmpty) 'description': description,
      });
      await Future.wait([loadAccounting(), loadDashboard()]);
      return (success: true, message: 'Internal transfer posted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<Map<String, dynamic>?> fetchFinancialReport(String endpoint, {Map<String, String>? query}) async {
    return _safeFetch(
      () => apiClient.getJson('/api/v1/accounting/reports/$endpoint', query: query),
    );
  }

  Future<({bool success, String message})> createCustomer(Map<String, dynamic> body) async {
    final tempId = 'temp_cust_${DateTime.now().millisecondsSinceEpoch}';
    final name = (body['name'] as String?)?.trim() ?? 'New Customer';
    final category = (body['category'] as String?) ?? 'CUSTOMER';
    final optimistic = CustomerModel(
      id: tempId,
      name: name,
      category: category,
      legalName: name,
      email: (body['email'] as String?) ?? '',
      phone: (body['phone'] as String?) ?? '',
      crNumber: (body['crNumber'] as String?) ?? '',
      vatNumber: (body['vatNumber'] as String?) ?? '',
      address: (body['address'] as String?) ?? '',
      notes: (body['notes'] as String?) ?? '',
    );
    customers.add(optimistic);
    customers.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    notifyListeners();

    try {
      await apiClient.postJson('/api/v1/customers', body);
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      return (success: true, message: 'Customer created.');
    } on ApiException catch (e) {
      customers.removeWhere((c) => c.id == tempId);
      notifyListeners();
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateCustomer(String id, Map<String, dynamic> body) async {
    try {
      await apiClient.patchJson('/api/v1/customers/$id', body);
      await loadInvoicingAndCustomers();
      return (success: true, message: 'Customer updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<Map<String, dynamic>?> getCustomerDetails(String customerId) async {
    final res = await _safeFetch(() => apiClient.getJson('/api/v1/customers/$customerId'));
    return res?['customer'] as Map<String, dynamic>?;
  }

  Future<({bool success, String message})> recordCustomerTabTransaction(
    String customerId,
    Map<String, dynamic> body,
  ) async {
    try {
      final res = await apiClient.postJson('/api/v1/customers/$customerId/tab-transactions', body);
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      final je = res['journalEntryNumber']?.toString();
      return (
        success: true,
        message: je != null && je.isNotEmpty
            ? 'Customer ledger updated & posted ($je).'
            : 'Customer ledger updated.',
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> createInvoice(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';

    // PATH 1: LOCAL-FIRST ZERO-LAG (< 5ms on SQLite WAL)
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      try {
        final outboxId = 'inv_${DateTime.now().microsecondsSinceEpoch}';
        final invNumber = await LocalRepository.generateNextInvoiceNumber(
          companyId,
          registerPrefix: 'R1',
        );

        final lines = (body['lines'] as List<dynamic>?) ?? [];
        double subtotal = 0.0;
        double taxTotal = 0.0;
        for (final line in lines) {
          final qty = (line['quantity'] as num?)?.toDouble() ?? 1.0;
          final price = (line['unitPrice'] as num?)?.toDouble() ?? 0.0;
          final lineSub = qty * price;
          final rate = (line['taxRate'] as num?)?.toDouble() ?? 0.10;
          subtotal += lineSub;
          taxTotal += lineSub * rate;
        }
        final total = subtotal + taxTotal;

        final localInv = InvoiceModel(
          id: outboxId,
          invoiceNumber: invNumber,
          invoiceType: 'TAX_INVOICE',
          customerId: body['customerId']?.toString() ?? '',
          customerName: body['inlineCustomer']?['name']?.toString() ?? 'Walk-in Customer',
          issueDate: DateTime.now(),
          dueDate: body['dueDate'] != null ? DateTime.tryParse(body['dueDate'].toString()) ?? DateTime.now() : DateTime.now(),
          subtotal: subtotal,
          taxAmount: taxTotal,
          totalAmount: total,
          paidAmount: 0.0,
          status: 'ISSUED',
          notes: body['notes']?.toString() ?? '',
          lines: lines.map((l) {
            final q = (l['quantity'] as num?)?.toDouble() ?? 1.0;
            final p = (l['unitPrice'] as num?)?.toDouble() ?? 0.0;
            final r = (l['taxRate'] as num?)?.toDouble() ?? 0.10;
            return InvoiceLineModel(
              description: l['description']?.toString() ?? '',
              quantity: q,
              unitPrice: p,
              vatTreatment: r > 0.001 ? 'standard' : 'zero',
            );
          }).toList(),
        );

        await LocalRepository.saveInvoice(localInv, companyId);
        await OutboxRepository.enqueue(
          id: '00000000-0000-0000-0000-${DateTime.now().millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0')}',
          companyId: companyId,
          entityType: 'INVOICE',
          action: 'CREATE',
          entityId: outboxId,
          payload: body,
        );

        invoices.insert(0, localInv);
        notifyListeners();

        // Background cloud sync
        unawaited(() async {
          try {
            await syncEngine.syncNow();
            await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
          } catch (_) {}
        }());

        return (
          success: true,
          message: 'Invoice $invNumber saved locally. Syncing in background.',
        );
      } catch (localErr) {
        debugPrint('Local invoice write error: $localErr');
      }
    }

    // PATH 2: FALLBACK TO REMOTE API
    try {
      await apiClient.postJson('/api/v1/invoices', body);
      unawaited(Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]));
      return (success: true, message: 'Tax invoice posted to AR ledger.');
    } catch (e) {
      return (success: false, message: e is ApiException ? e.message : 'Failed to create invoice.');
    }
  }

  Future<({bool success, String message})> updateInvoiceStatus(
    String invoiceId, {
    required String status,
    double? amountPaid,
    String paymentMethod = 'BANK',
    double? cashAmount,
    double? bankAmount,
  }) async {
    try {
      await apiClient.patchJson('/api/v1/invoices/$invoiceId/status', {
        'status': status,
        'amountPaid': ?amountPaid,
        'paymentMethod': paymentMethod,
        'cashAmount': ?cashAmount,
        'bankAmount': ?bankAmount,
      });
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Invoice status & ledger accounts updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> cancelInvoice(String invoiceId, {String? reason}) async {
    try {
      await apiClient.postJson('/api/v1/invoices/$invoiceId/cancel', {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Invoice cancelled. Reversing journals posted & stock returned.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateInvoice(String invoiceId, Map<String, dynamic> body) async {
    try {
      await apiClient.putJson('/api/v1/invoices/$invoiceId', body);
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Invoice updated and ledger balanced.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<Map<String, dynamic>?> getCustomerStatement(
    String customerId, {
    String? startDate,
    String? endDate,
  }) async {
    try {
      final query = <String, String>{};
      if (startDate != null && startDate.isNotEmpty) query['startDate'] = startDate;
      if (endDate != null && endDate.isNotEmpty) query['endDate'] = endDate;
      final res = await apiClient.getJson('/api/v1/customers/$customerId/statement', query: query);
      return res;
    } catch (e) {
      debugPrint('Statement fetch error: $e');
      return null;
    }
  }

  Future<List<JournalEntryModel>> loadJournalEntriesFiltered({
    String? search,
    String? startDate,
    String? endDate,
    String? status,
  }) async {
    try {
      final query = <String, String>{};
      if (search != null && search.trim().isNotEmpty) query['search'] = search.trim();
      if (startDate != null && startDate.trim().isNotEmpty) query['startDate'] = startDate.trim();
      if (endDate != null && endDate.trim().isNotEmpty) query['endDate'] = endDate.trim();
      if (status != null && status.trim().isNotEmpty) query['status'] = status.trim();

      final res = await apiClient.getJson('/api/v1/accounting/journals', query: query);
      if (res['entries'] is List) {
        return (res['entries'] as List)
            .whereType<Map<String, dynamic>>()
            .map(JournalEntryModel.fromJson)
            .toList();
      }
      return journalEntries;
    } catch (e) {
      debugPrint('Filtered journals error: $e');
      return journalEntries;
    }
  }

  Future<({bool success, String message})> updateSupplier(String id, Map<String, dynamic> body) async {
    try {
      await apiClient.patchJson('/api/v1/suppliers/$id', body);
      await loadProductsAndInventory();
      return (success: true, message: 'Supplier details updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> createPurchaseBill(Map<String, dynamic> body) async {
    try {
      await apiClient.postJson('/api/v1/purchases', body);
      await Future.wait([
        loadPurchases(),
        loadInvoicingAndCustomers(),
        loadProductsAndInventory(),
        loadAccounting(),
        loadDashboard(),
      ]);
      return (success: true, message: 'Purchase bill recorded.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> payPurchaseBill(String billId, Map<String, dynamic> body) async {
    try {
      await apiClient.postJson('/api/v1/purchases/$billId/pay', body);
      await Future.wait([
        loadPurchases(),
        loadInvoicingAndCustomers(),
        loadAccounting(),
        loadDashboard(),
      ]);
      return (success: true, message: 'Supplier payment posted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> createExpense(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';

    // PATH 1: LOCAL-FIRST ZERO-LAG (< 5ms on SQLite WAL)
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      try {
        final outboxId = 'exp_${DateTime.now().microsecondsSinceEpoch}';
        final amt = (body['amount'] as num?)?.toDouble() ?? 0.0;
        final tax = (body['taxAmount'] as num?)?.toDouble() ?? 0.0;
        final desc = body['description']?.toString() ?? 'Operating Expense';
        final catId = body['categoryId']?.toString() ?? '';
        final catName = expenseCategories.firstWhere(
          (c) => c.id == catId,
          orElse: () => ExpenseCategoryModel(id: catId, name: 'General'),
        ).name;

        final localExp = ExpenseModel(
          id: outboxId,
          expenseCode: 'EXP-${DateTime.now().millisecondsSinceEpoch % 100000}',
          category: catName,
          categoryId: catId,
          description: desc,
          amount: amt,
          taxAmount: tax,
          paymentSource: body['paymentMethod']?.toString() ?? 'CASH',
          date: body['expenseDate'] != null ? DateTime.tryParse(body['expenseDate'].toString()) ?? DateTime.now() : DateTime.now(),
          loggedBy: authService.currentUser?.fullName ?? 'Cashier',
        );

        await LocalRepository.saveExpense(localExp, companyId);
        await OutboxRepository.enqueue(
          id: '00000000-0000-0000-0000-${DateTime.now().millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0')}',
          companyId: companyId,
          entityType: 'EXPENSE',
          action: 'CREATE',
          entityId: outboxId,
          payload: body,
        );

        expenses.insert(0, localExp);
        notifyListeners();

        // Background cloud sync
        unawaited(() async {
          try {
            await syncEngine.syncNow();
            await Future.wait([loadExpenses(), loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
          } catch (_) {}
        }());

        return (
          success: true,
          message: 'Expense saved locally (${localExp.expenseCode}). Syncing in background.',
        );
      } catch (localErr) {
        debugPrint('Local expense write error: $localErr');
      }
    }

    // PATH 2: FALLBACK TO REMOTE API
    try {
      final res = await apiClient.postJson('/api/v1/expenses', body);
      if (res['expense'] is Map<String, dynamic>) {
        expenses.insert(0, ExpenseModel.fromJson(res['expense'] as Map<String, dynamic>));
        notifyListeners();
      }
      unawaited(Future.wait([
        loadExpenses(),
        loadInvoicingAndCustomers(),
        loadAccounting(),
        loadDashboard(),
      ]));
      final je = (res['expense'] is Map && res['expense']['journalEntry'] is Map)
          ? res['expense']['journalEntry']['entryNumber']?.toString()
          : null;
      return (
        success: true,
        message: je != null ? 'Expense posted & ledger updated ($je).' : 'Expense posted.',
      );
    } catch (e) {
      return (success: false, message: e is ApiException ? e.message : 'Failed to record expense.');
    }
  }

  Future<({bool success, String message})> editExpense(String id, Map<String, dynamic> body) async {
    try {
      await apiClient.patchJson('/api/v1/expenses/$id', body);
      await Future.wait([
        loadExpenses(),
        loadInvoicingAndCustomers(),
        loadAccounting(),
        loadDashboard(),
      ]);
      return (success: true, message: 'Expense and ledger entry updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> deleteExpense(String id) async {
    try {
      final res = await apiClient.deleteJson('/api/v1/expenses/$id');
      expenses.removeWhere((e) => e.id == id);
      notifyListeners();
      await Future.wait([
        loadExpenses(),
        loadInvoicingAndCustomers(),
        loadAccounting(),
        loadDashboard(),
      ]);
      final rev = res['reversalEntryNumber']?.toString();
      return (
        success: true,
        message: rev != null && rev.isNotEmpty
            ? 'Expense deleted & reversed ($rev).'
            : 'Expense deleted.',
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({String? fileName, String? fileData})> getExpenseReceipt(String expenseId) async {
    final res = await apiClient.getJson('/api/v1/expenses/$expenseId/receipt');
    final rec = res['receipt'] is Map ? res['receipt'] as Map<String, dynamic> : const <String, dynamic>{};
    return (
      fileName: rec['receiptFileName']?.toString(),
      fileData: rec['receiptFileData']?.toString(),
    );
  }

  Future<({bool success, String message})> createExpenseCategory(String name) async {
    try {
      await apiClient.postJson('/api/v1/expenses/categories', {'name': name.trim()});
      await loadExpenses();
      return (success: true, message: 'Category added.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> createRecurringExpense(Map<String, dynamic> body) async {
    try {
      await apiClient.postJson('/api/v1/expenses/recurring', body);
      await loadExpenses();
      return (success: true, message: 'Recurring schedule saved.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateRecurringExpense(String id, Map<String, dynamic> body) async {
    try {
      await apiClient.patchJson('/api/v1/expenses/recurring/$id', body);
      await loadExpenses();
      return (success: true, message: 'Recurring expense updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> processDueRecurringExpenses() async {
    try {
      final res = await apiClient.postJson('/api/v1/expenses/recurring/process-due', {});
      await Future.wait([loadExpenses(), loadAccounting(), loadDashboard()]);
      return (
        success: true,
        message: 'Processed ${res['processedCount'] ?? 0} due recurring expenses.',
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message, String? inviteToken})> inviteMember({
    required String email,
    required String roleId,
    int? validDays,
  }) async {
    try {
      final res = await apiClient.postJson('/api/v1/members/invite', {
        'email': email.trim(),
        'roleId': roleId,
        if (validDays != null && validDays > 0) 'validDays': validDays,
      });
      await loadTeamAndRbac();
      return (
        success: true,
        message: 'Invitation created for $email.',
        inviteToken: res['token']?.toString(),
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message, inviteToken: null);
    }
  }

  Future<({bool success, String message})> updateMemberRoles(
    String memberId,
    List<String> roleIds,
  ) async {
    try {
      await apiClient.patchJson('/api/v1/members/$memberId/roles', {'roleIds': roleIds});
      await loadTeamAndRbac();
      return (success: true, message: 'Member roles updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> transferOwnership(String newOwnerUserId) async {
    try {
      final res = await apiClient.postJson('/api/v1/members/transfer-ownership', {
        'newOwnerUserId': newOwnerUserId,
      });
      await loadTeamAndRbac();
      return (
        success: true,
        message: (res['message'] as String?) ?? 'Company ownership transferred successfully.',
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> removeMember(String memberId) async {
    try {
      await apiClient.deleteJson('/api/v1/members/$memberId');
      await loadTeamAndRbac();
      return (success: true, message: 'Member removed.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> createRole(Map<String, dynamic> body) async {
    try {
      await apiClient.postJson('/api/v1/roles', body);
      await loadTeamAndRbac();
      return (success: true, message: 'Role created.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateRole(String roleId, Map<String, dynamic> body) async {
    try {
      await apiClient.patchJson('/api/v1/roles/$roleId', body);
      await loadTeamAndRbac();
      return (success: true, message: 'Role updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> deleteRole(String roleId) async {
    try {
      await apiClient.deleteJson('/api/v1/roles/$roleId');
      await loadTeamAndRbac();
      return (success: true, message: 'Role deleted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  /// Exports a portable JSON backup of all currently loaded accounting & operational records.
  /// Available even during a Day-3 Critical Update lock so customers never lose access to their data.
  String buildOfflineBackupJson() {
    final snapshot = {
      'exportedAtUtc': DateTime.now().toUtc().toIso8601String(),
      'company': authService.currentCompany?.toJson(),
      'accounts': chartOfAccounts
          .map((a) => {
                'code': a.code,
                'name': a.name,
                'category': a.category,
                'normalBalance': a.normalBalance,
                'balance': a.currentBalance,
              })
          .toList(),
      'journals': journalEntries
          .map((j) => {
                'reference': j.referenceNumber,
                'date': j.date.toIso8601String(),
                'description': j.description,
                'status': j.status,
                'lines': j.lines
                    .map((l) => {
                          'accountCode': l.accountCode,
                          'accountName': l.accountName,
                          'debit': l.debit,
                          'credit': l.credit,
                        })
                    .toList(),
              })
          .toList(),
      'invoices': invoices
          .map((i) => {
                'invoiceNumber': i.invoiceNumber,
                'customerName': i.customerName,
                'total': i.totalAmount,
                'paid': i.paidAmount,
                'status': i.status,
              })
          .toList(),
      'products': products
          .map((p) => {
                'sku': p.sku,
                'name': p.name,
                'stockQuantity': p.stockQuantity,
                'purchaseCost': p.purchaseCost,
                'sellingPrice': p.sellingPrice,
              })
          .toList(),
      'expenses': expenses
          .map((e) => {
                'code': e.expenseCode,
                'category': e.category,
                'amount': e.amount,
                'date': e.date.toIso8601String(),
              })
          .toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(snapshot);
  }

  Future<String> exportOfflineBackupFile() async {
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final jsonText = buildOfflineBackupJson();
    return PlatformHelper.writeBackupJsonFile('apex-ledger-backup-$stamp.json', jsonText);
  }
}
