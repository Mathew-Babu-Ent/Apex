import 'dart:async';
import 'dart:convert';
import 'dart:math';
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
import '../utils/bahrain_bank_presets.dart';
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
  List<EstimateModel> estimates = [];
  List<CreditNoteModel> creditNotes = [];
  List<DeliveryNoteModel> deliveryNotes = [];
  List<ReceiptVoucherModel> receiptVouchers = [];
  List<CustomerModel> customers = [];
  List<PartyModel> parties = [];
  List<PartyModel> get receivableParties => parties.where((p) => p.isCustomer).toList();
  List<PartyModel> get payableParties => parties.where((p) => p.isSupplier).toList();
  AccountHierarchyTreeModel? accountHierarchy;
  AgingReportModel? receivablesAging;
  AgingReportModel? payablesAging;
  List<PurchaseBillModel> purchaseBills = [];
  String? pendingPurchaseBillNumber;
  String? pendingInvoiceNumber;
  String? pendingExpenseCode;
  String? pendingJournalEntryRef;

  void requestOpenPurchaseBill(String billNumber) {
    pendingPurchaseBillNumber = billNumber.trim();
    notifyListeners();
  }

  void requestOpenInvoice(String invoiceNumber) {
    pendingInvoiceNumber = invoiceNumber.trim();
    notifyListeners();
  }

  void requestOpenExpense(String expenseCode) {
    pendingExpenseCode = expenseCode.trim();
    notifyListeners();
  }

  void requestOpenJournalEntry(String entryRef) {
    pendingJournalEntryRef = entryRef.trim();
    notifyListeners();
  }
  List<PurchaseOrderModel> purchaseOrders = [];
  List<VendorCreditModel> vendorCredits = [];
  List<PaymentVoucherModel> paymentVouchers = [];
  List<BankReconciliationModel> bankReconciliations = [];
  List<ExpenseModel> expenses = [];
  List<ExpenseCategoryModel> expenseCategories = [];
  List<RecurringExpenseModel> recurringExpenses = [];
  List<MemberModel> members = [];
  List<RoleModel> roles = [];
  List<PermissionCategory> permissionCatalog = List.from(defaultPermissionCatalog);
  List<ActivityLogModel> activityLogs = [];
  List<Map<String, dynamic>> posSales = [];
  List<CategorizationRuleModel> categorizationRules = [];
  List<ImportBatchModel> importBatches = [];

  String? activePosSessionId;
  double activePosOpeningFloat = 0.0;
  String posReceiptsFolder = '';
  Map<String, dynamic>? cachedProfitAndLoss;
  Map<String, dynamic>? cachedBalanceSheet;
  Map<String, dynamic>? cachedTrialBalance;
  bool hasLoadedDashboard = false;
  bool isLoadingInventory = false;
  bool isLoadingAccounting = false;
  bool isLoadingReports = false;
  bool isLoadingParties = false;
  bool isLoadingAging = false;
  Future<void>? _refreshInFlight;
  Future<void>? _bgSyncInFlight;
  final Set<String> _dismissedNotificationKeys = {};
  late final SyncEngine syncEngine;

  ApexStore({
    required this.apiClient,
    required this.authService,
    required this.updateService,
    SyncEngine? syncEngine,
  }) {
    this.syncEngine = syncEngine ??
        SyncEngine(
          apiClient: apiClient,
          autoStart: false,
          getCompanyId: () => authService.currentCompany?.id ?? '',
        );
    this.syncEngine.getCompanyId ??= () => authService.currentCompany?.id ?? '';
    this.syncEngine.onPullCompleted = _handleBackgroundPullCompleted;
  }

  void _handleBackgroundPullCompleted() {
    final compId = authService.currentCompany?.id ?? '';
    if (compId.isNotEmpty) {
      unawaited(hydrateFromLocalStorage(compId));
    }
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

  Future<T> _safeLocalLoad<T>(
    String label,
    Future<T> Function() fn,
    T fallback,
  ) async {
    try {
      return await fn();
    } catch (e) {
      debugPrint('Local SQLite [$label] load note: $e');
      return fallback;
    }
  }

  /// Instant offline hydration from local SQLite database (parallel reads, sub-15ms),
  /// isolating each table read so a schema issue in one table never blanks other modules.
  Future<void> hydrateFromLocalStorage(String companyId) async {
    if (!LocalDatabase.isInitialized || companyId.isEmpty) return;

    final results = await Future.wait<dynamic>([
      _safeLocalLoad('products', () => LocalRepository.loadProducts(companyId), <ProductModel>[]),
      _safeLocalLoad('categories', () => LocalRepository.loadCategories(companyId), <ProductCategoryModel>[]),
      _safeLocalLoad('suppliers', () => LocalRepository.loadSuppliers(companyId), <SupplierModel>[]),
      _safeLocalLoad('stockMovements', () => LocalRepository.loadStockMovements(companyId), <StockMovementModel>[]),
      _safeLocalLoad('customers', () => LocalRepository.loadCustomers(companyId), <CustomerModel>[]),
      _safeLocalLoad('invoices', () => LocalRepository.loadInvoices(companyId), <InvoiceModel>[]),
      _safeLocalLoad('expenses', () => LocalRepository.loadExpenses(companyId), <ExpenseModel>[]),
      _safeLocalLoad('accounts', () => LocalRepository.loadAccounts(companyId), <AccountModel>[]),
      _safeLocalLoad('journals', () => LocalRepository.loadJournalEntries(companyId), <JournalEntryModel>[]),
      _safeLocalLoad('purchases', () => LocalRepository.loadPurchases(companyId), <PurchaseBillModel>[]),
      _safeLocalLoad('purchaseOrders', () => LocalRepository.loadPurchaseOrders(companyId), <PurchaseOrderModel>[]),
      _safeLocalLoad('estimates', () => LocalRepository.loadEstimates(companyId), <EstimateModel>[]),
      _safeLocalLoad('creditNotes', () => LocalRepository.loadCreditNotes(companyId), <CreditNoteModel>[]),
      _safeLocalLoad('vendorCredits', () => LocalRepository.loadVendorCredits(companyId), <VendorCreditModel>[]),
      _safeLocalLoad('deliveryNotes', () => LocalRepository.loadDeliveryNotes(companyId), <DeliveryNoteModel>[]),
      _safeLocalLoad('receiptVouchers', () => LocalRepository.loadReceiptVouchers(companyId), <ReceiptVoucherModel>[]),
      _safeLocalLoad('paymentVouchers', () => LocalRepository.loadPaymentVouchers(companyId), <PaymentVoucherModel>[]),
      _safeLocalLoad('bankReconciliations', () => LocalRepository.loadBankReconciliations(companyId), <BankReconciliationModel>[]),
      _safeLocalLoad('sales', () => LocalRepository.loadSales(companyId), <Map<String, dynamic>>[]),
      _safeLocalLoad('members', () => LocalRepository.loadMembers(companyId), <MemberModel>[]),
      _safeLocalLoad('roles', () => LocalRepository.loadRoles(companyId), <RoleModel>[]),
      _safeLocalLoad('activityLogs', () => LocalRepository.loadActivityLogs(companyId), <ActivityLogModel>[]),
      _safeLocalLoad('expenseCategories', () => LocalRepository.loadExpenseCategories(companyId), <ExpenseCategoryModel>[]),
      _safeLocalLoad('recurringExpenses', () => LocalRepository.loadRecurringExpenses(companyId), <RecurringExpenseModel>[]),
      _safeLocalLoad('categorizationRules', () => LocalRepository.loadCategorizationRules(companyId), <CategorizationRuleModel>[]),
      _safeLocalLoad('importBatches', () => LocalRepository.loadImportBatches(companyId), <ImportBatchModel>[]),
      _safeLocalLoad('parties', () => LocalRepository.loadParties(companyId), <PartyModel>[]),
      _safeLocalLoad<AccountHierarchyTreeModel?>('accountHierarchy', () => LocalRepository.loadAccountHierarchy(companyId), null),
    ]);

    final localProds = results[0] as List<ProductModel>;
    final localCats = results[1] as List<ProductCategoryModel>;
    final localSuppliers = results[2] as List<SupplierModel>;
    final localMovements = results[3] as List<StockMovementModel>;
    final localCusts = results[4] as List<CustomerModel>;
    final localInvs = results[5] as List<InvoiceModel>;
    final localExps = results[6] as List<ExpenseModel>;
    final localAccs = results[7] as List<AccountModel>;
    final localJournals = results[8] as List<JournalEntryModel>;
    final localPurchases = results[9] as List<PurchaseBillModel>;
    final localPos = results[10] as List<PurchaseOrderModel>;
    final localEstimates = results[11] as List<EstimateModel>;
    final localCreditNotes = results[12] as List<CreditNoteModel>;
    final localVendorCredits = results[13] as List<VendorCreditModel>;
    final localDns = results[14] as List<DeliveryNoteModel>;
    final localRvs = results[15] as List<ReceiptVoucherModel>;
    final localPvs = results[16] as List<PaymentVoucherModel>;
    final localRecs = results[17] as List<BankReconciliationModel>;
    final localSales = results[18] as List<Map<String, dynamic>>;
    final localMembers = results[19] as List<MemberModel>;
    final localRoles = results[20] as List<RoleModel>;
    final localLogs = results[21] as List<ActivityLogModel>;
    final localExpCats = results[22] as List<ExpenseCategoryModel>;
    final localRecurring = results[23] as List<RecurringExpenseModel>;
    final localRules = results[24] as List<CategorizationRuleModel>;
    final localBatches = results[25] as List<ImportBatchModel>;
    final localParties = results[26] as List<PartyModel>;
    final localHierarchy = results[27] as AccountHierarchyTreeModel?;

    if (localProds.isNotEmpty) products = localProds;
    if (localCats.isNotEmpty) productCategories = localCats;
    if (localSuppliers.isNotEmpty) suppliers = localSuppliers;
    if (localMovements.isNotEmpty) stockMovements = localMovements;
    if (localCusts.isNotEmpty) customers = localCusts;
    if (localInvs.isNotEmpty) invoices = localInvs;
    if (localEstimates.isNotEmpty) estimates = localEstimates;
    if (localDns.isNotEmpty) deliveryNotes = localDns;
    if (localRvs.isNotEmpty) receiptVouchers = localRvs;
    if (localExps.isNotEmpty) expenses = localExps;
    if (localAccs.isNotEmpty) {
      chartOfAccounts = localAccs;
      cachedProfitAndLoss ??= buildLocalProfitAndLoss();
      cachedBalanceSheet ??= buildLocalBalanceSheet();
      cachedTrialBalance ??= buildLocalTrialBalance();
    }
    if (localJournals.isNotEmpty) journalEntries = localJournals;
    if (localPurchases.isNotEmpty) purchaseBills = localPurchases;
    if (localPos.isNotEmpty) purchaseOrders = localPos;
    if (localCreditNotes.isNotEmpty) creditNotes = localCreditNotes;
    if (localVendorCredits.isNotEmpty) vendorCredits = localVendorCredits;
    if (localPvs.isNotEmpty) paymentVouchers = localPvs;
    if (localRecs.isNotEmpty) bankReconciliations = localRecs;
    if (localSales.isNotEmpty) posSales = List<Map<String, dynamic>>.from(localSales);
    if (localMembers.isNotEmpty) members = localMembers;
    if (localRoles.isNotEmpty) roles = localRoles;
    if (localLogs.isNotEmpty) activityLogs = localLogs;
    if (localExpCats.isNotEmpty) expenseCategories = localExpCats;
    if (localRecurring.isNotEmpty) recurringExpenses = localRecurring;
    if (localRules.isNotEmpty) categorizationRules = localRules;
    if (localBatches.isNotEmpty) importBatches = localBatches;
    if (localParties.isNotEmpty) parties = localParties;
    if (localHierarchy != null) accountHierarchy = localHierarchy;

    notifyListeners();
  }

  /// Load initial workspace snapshot cleanly without blocking UI on cloud latency.
  /// Deduplicates concurrent login/bootstrap triggers so startup never floods the server.
  Future<void> refreshAll({
    String timeframe = 'this_month',
    bool backgroundIfCached = true,
  }) {
    if (!authService.isAuthenticated) return Future.value();
    if (_refreshInFlight != null) {
      if (backgroundIfCached) return _refreshInFlight!;
      return _refreshInFlight!.then((_) => _bgSyncInFlight ?? Future.value());
    }
    final future = _executeRefreshAll(
      timeframe: timeframe,
      backgroundIfCached: backgroundIfCached,
    ).whenComplete(() {
      _refreshInFlight = null;
    });
    _refreshInFlight = future;
    return future;
  }

  Future<void> _executeRefreshAll({
    String timeframe = 'this_month',
    bool backgroundIfCached = true,
  }) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (companyId.isNotEmpty) {
      await hydrateFromLocalStorage(companyId);
    }

    // Only treat workspace as locally ready when real records exist (not merely an open empty DB).
    final hasLocalData = products.isNotEmpty ||
        invoices.isNotEmpty ||
        customers.isNotEmpty ||
        chartOfAccounts.isNotEmpty ||
        expenses.isNotEmpty;

    if (!hasLocalData) {
      _isLoading = true;
      _lastError = null;
      notifyListeners();
    }

    if (_bgSyncInFlight != null) {
      if (!backgroundIfCached) {
        await _bgSyncInFlight;
      } else {
        return;
      }
    }

    Future<void> runStaggeredSync() async {
      try {
        // Batch 1 pulls unified sync snapshot + dashboard + accounting + inventory without starving inventory.
        await Future.wait([
          syncEngine.pullNow(),
          loadDashboard(timeframe: timeframe),
          loadAccounting(),
          loadProductsAndInventory(),
        ]);
        await Future.wait([
          loadInvoicingAndCustomers(),
          loadPurchases(),
          loadExpenses(),
          loadPosSales(),
        ]);
        await Future.wait([
          loadTeamAndRbac(),
          loadAuditLogs(),
          refreshFinancialReports(refreshLedger: false),
        ]);
      } catch (e) {
        _lastError = e.toString();
      } finally {
        _bgSyncInFlight = null;
        if (!hasLocalData) {
          _isLoading = false;
          notifyListeners();
        }
      }
    }

    final syncFuture = runStaggeredSync();
    _bgSyncInFlight = syncFuture;
    if (hasLocalData && backgroundIfCached) {
      unawaited(syncFuture);
    } else {
      await syncFuture;
    }
  }

  static final List<PermissionCategory> defaultPermissionCatalog = [
    PermissionCategory(
      key: 'company',
      title: 'Company',
      items: [
        PermissionItem(key: 'company.view', label: 'View Company Details', description: 'Can view company profile and settings'),
        PermissionItem(key: 'company.edit', label: 'Edit Company Details', description: 'Can edit company legal information and tax settings'),
        PermissionItem(key: 'company.settings', label: 'Manage Settings', description: 'Can update general business parameters'),
        PermissionItem(key: 'company.members', label: 'Manage Employees', description: 'Can invite, edit, or remove staff members'),
        PermissionItem(key: 'company.roles', label: 'Manage Roles', description: 'Can create and configure custom roles and permissions'),
      ],
    ),
    PermissionCategory(
      key: 'sales',
      title: 'Sales & POS',
      items: [
        PermissionItem(key: 'sales.view', label: 'View Sales History', description: 'Can review past transactions and receipts'),
        PermissionItem(key: 'sales.create', label: 'Process Sales', description: 'Can operate POS terminal and checkout customers'),
        PermissionItem(key: 'sales.cancel', label: 'Void Sales', description: 'Can void incomplete or erroneous sales'),
        PermissionItem(key: 'sales.refund', label: 'Issue Refunds', description: 'Can process customer returns and refund payments'),
        PermissionItem(key: 'sales.discount', label: 'Apply Discounts', description: 'Can apply percentage or fixed discounts'),
        PermissionItem(key: 'sales.price_override', label: 'Price Override', description: 'Can alter unit price at checkout'),
      ],
    ),
    PermissionCategory(
      key: 'inventory',
      title: 'Inventory',
      items: [
        PermissionItem(key: 'inventory.view', label: 'View Stock', description: 'Can inspect product quantities and costs'),
        PermissionItem(key: 'inventory.create', label: 'Add Products', description: 'Can register new items and barcodes'),
        PermissionItem(key: 'inventory.edit', label: 'Edit Products', description: 'Can modify prices, SKUs, and categories'),
        PermissionItem(key: 'inventory.adjust', label: 'Adjust Stock', description: 'Can record manual count adjustments and waste'),
        PermissionItem(key: 'inventory.suppliers', label: 'Manage Suppliers', description: 'Can add and update vendor records'),
      ],
    ),
    PermissionCategory(
      key: 'invoicing',
      title: 'Invoicing',
      items: [
        PermissionItem(key: 'invoicing.view', label: 'View Invoices', description: 'Can view issued tax invoices'),
        PermissionItem(key: 'invoicing.create', label: 'Create Invoices', description: 'Can issue new tax invoices to customers'),
        PermissionItem(key: 'invoicing.edit', label: 'Edit Invoices', description: 'Can update unpaid drafts and line specs'),
        PermissionItem(key: 'invoicing.cancel', label: 'Cancel Invoices', description: 'Can cancel or credit-note customer invoices'),
        PermissionItem(key: 'invoicing.pay', label: 'Record Payments', description: 'Can record customer invoice receipts'),
      ],
    ),
    PermissionCategory(
      key: 'purchases',
      title: 'Purchases & Bills',
      items: [
        PermissionItem(key: 'purchases.view', label: 'View Purchases', description: 'Can review supplier bills and purchase invoices'),
        PermissionItem(key: 'purchases.create', label: 'Record Purchases', description: 'Can record supplier bills and expenses'),
        PermissionItem(key: 'purchases.edit', label: 'Edit Purchases', description: 'Can modify purchase bills'),
        PermissionItem(key: 'purchases.pay', label: 'Pay Bills', description: 'Can record payments for supplier bills'),
      ],
    ),
    PermissionCategory(
      key: 'expenses',
      title: 'Expenses',
      items: [
        PermissionItem(key: 'expenses.view', label: 'View Expenses', description: 'Can view operational expenses'),
        PermissionItem(key: 'expenses.create', label: 'Record Expenses', description: 'Can record operational expenses'),
        PermissionItem(key: 'expenses.recurring_manage', label: 'Manage Recurring Expenses', description: 'Can setup, pause, and process recurring expenses'),
      ],
    ),
    PermissionCategory(
      key: 'accounting',
      title: 'Accounting',
      items: [
        PermissionItem(key: 'accounting.accounts.view', label: 'View Chart of Accounts', description: 'Can review account hierarchy'),
        PermissionItem(key: 'accounting.accounts.manage', label: 'Manage Accounts', description: 'Can add or edit ledger accounts'),
        PermissionItem(key: 'accounting.journal.view', label: 'View Journal Entries', description: 'Can view journal transactions'),
        PermissionItem(key: 'accounting.journal.post', label: 'Post Manual Entries', description: 'Can post manual adjusting journal entries'),
        PermissionItem(key: 'accounting.journal.edit', label: 'Edit Journal Entries', description: 'Can edit journal entries with audit revision tracking'),
        PermissionItem(key: 'accounting.journal.reverse', label: 'Reverse Entries', description: 'Can reverse posted journal entries'),
        PermissionItem(key: 'accounting.audit.view', label: 'View Audit History', description: 'Can view journal revision history and audit details'),
        PermissionItem(key: 'accounting.transfers', label: 'Liquidity Transfers', description: 'Can execute internal liquidity transfers between cash and bank'),
        PermissionItem(key: 'accounting.reports.view', label: 'View Financial Reports', description: 'Can access Trial Balance, P&L, Balance Sheet'),
        PermissionItem(key: 'accounting.reports.export', label: 'Export Reports', description: 'Can export reports to Excel/PDF'),
      ],
    ),
  ];

  void clearWorkspace() {
    dashboardSummary = OwnerDashboardSummary();
    products = [];
    productCategories = [];
    suppliers = [];
    stockMovements = [];
    chartOfAccounts = [];
    journalEntries = [];
    invoices = [];
    estimates = [];
    creditNotes = [];
    deliveryNotes = [];
    receiptVouchers = [];
    customers = [];
    parties = [];
    accountHierarchy = null;
    receivablesAging = null;
    payablesAging = null;
    purchaseBills = [];
    purchaseOrders = [];
    vendorCredits = [];
    paymentVouchers = [];
    bankReconciliations = [];
    expenses = [];
    expenseCategories = [];
    recurringExpenses = [];
    members = [];
    roles = [];
    permissionCatalog = List.from(defaultPermissionCatalog);
    activityLogs = [];
    posSales = [];
    categorizationRules = [];
    importBatches = [];
    activePosSessionId = null;
    activePosOpeningFloat = 0.0;
    cachedProfitAndLoss = null;
    cachedBalanceSheet = null;
    cachedTrialBalance = null;
    hasLoadedDashboard = false;
    isLoadingInventory = false;
    isLoadingAccounting = false;
    isLoadingReports = false;
    isLoadingParties = false;
    isLoadingAging = false;
    _refreshInFlight = null;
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

  static final Random _secureRandom = Random.secure();

  /// Generates an RFC-4122 v4 UUID for collision-free local entity IDs & sync_outbox keys.
  static String _nextOutboxUuid() {
    final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    final h = bytes.map(hex).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20, 32)}';
  }

  /// Rounds BHD amounts strictly to 3 decimal places (0.001 BHD = 1 fils, HALF_UP equivalent).
  static double _roundBhd(double value) {
    if (value.isNaN || value.isInfinite) return 0.0;
    return (value >= 0 ? (value * 1000.0 + 1e-9).round() : -((-value * 1000.0 + 1e-9).round())) / 1000.0;
  }

  /// Local double-entry accounting engine: validates balance invariant, persists
  /// balanced JournalEntryModel rows, and updates Chart of Accounts T-account balances in SQLite.
  Future<JournalEntryModel?> _applyLocalJournalPosting({
    required String companyId,
    required String description,
    required String sourceTransaction,
    required List<({String accountCode, double debit, double credit, String? lineDesc})> lines,
    DateTime? date,
  }) async {
    if (companyId.isEmpty || lines.length < 2) return null;
    if (chartOfAccounts.isEmpty && LocalDatabase.isInitialized) {
      chartOfAccounts = await LocalRepository.loadAccounts(companyId);
    }

    final accByCode = {for (final a in chartOfAccounts) a.code: a};
    double totalDeb = 0.0;
    double totalCred = 0.0;
    final builtLines = <JournalLineModel>[];

    for (final raw in lines) {
      final d = _roundBhd(raw.debit);
      final c = _roundBhd(raw.credit);
      if (d <= 0 && c <= 0) continue;
      totalDeb = _roundBhd(totalDeb + d);
      totalCred = _roundBhd(totalCred + c);
      final acc = accByCode[raw.accountCode];
      builtLines.add(JournalLineModel(
        accountId: acc?.id ?? 'ACC-${raw.accountCode}',
        accountCode: raw.accountCode,
        accountName: acc?.name ?? 'Account ${raw.accountCode}',
        debit: d,
        credit: c,
        description: raw.lineDesc ?? description,
      ));
    }

    if (builtLines.length < 2 || (totalDeb - totalCred).abs() > 0.001) {
      debugPrint('Skipped unbalanced local journal "$description": D=$totalDeb C=$totalCred');
      return null;
    }

    final entryDate = date ?? DateTime.now();
    final refNum = 'JE-LOC-${DateTime.now().millisecondsSinceEpoch.toString().substring(6)}';
    final entry = JournalEntryModel(
      id: _nextOutboxUuid(),
      referenceNumber: refNum,
      date: entryDate,
      description: description,
      sourceTransaction: sourceTransaction,
      status: 'POSTED',
      createdBy: authService.currentUser?.fullName ?? 'System',
      lines: builtLines,
    );

    journalEntries.insert(0, entry);

    for (final l in builtLines) {
      final idx = chartOfAccounts.indexWhere((a) => a.code == l.accountCode);
      if (idx >= 0) {
        final acc = chartOfAccounts[idx];
        final isDebitNormal = acc.normalBalance.toUpperCase() == 'DEBIT';
        final delta = isDebitNormal ? (l.debit - l.credit) : (l.credit - l.debit);
        acc.currentBalance = _roundBhd(acc.currentBalance + delta);
      }
    }

    if (LocalDatabase.isInitialized) {
      unawaited(LocalRepository.saveJournalEntries([entry], companyId));
      unawaited(LocalRepository.saveAccounts(
        chartOfAccounts,
        companyId,
        pruneSeededPlaceholders: false,
      ));
    }
    _appendLocalActivityLog(
      companyId: companyId,
      action: sourceTransaction,
      category: 'JournalEntry',
      relatedRecord: '$refNum — $description',
    );
    return entry;
  }

  /// Records a local audit trail item immediately in memory & SQLite for offline visibility.
  void _appendLocalActivityLog({
    required String companyId,
    required String action,
    required String category,
    required String relatedRecord,
  }) {
    final log = ActivityLogModel(
      id: _nextOutboxUuid(),
      timestamp: DateTime.now(),
      memberName: authService.currentUser?.fullName ?? 'Staff',
      action: action,
      category: category,
      relatedRecord: relatedRecord,
      result: 'Success',
    );
    activityLogs.insert(0, log);
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      unawaited(LocalRepository.saveActivityLogs([log], companyId));
    }
  }

  /// Offline fallback for Financial Statements derived strictly from local Chart of Accounts.
  Map<String, dynamic> buildLocalProfitAndLoss() {
    List<Map<String, dynamic>> mapCat(bool Function(AccountModel a) pred) =>
        chartOfAccounts.where(pred).map((a) {
          final rounded = _roundBhd(a.currentBalance);
          return {
            'code': a.code,
            'name': a.name,
            'amount': rounded,
            'balance': rounded,
          };
        }).toList();

    final revList = mapCat((a) => a.category.toLowerCase().startsWith('reven'));
    final cogsList = mapCat((a) => a.code.startsWith('5'));
    final opexList = mapCat((a) => a.category.toLowerCase().startsWith('expense') && !a.code.startsWith('5'));

    final revTotal = _roundBhd(revList.fold(0.0, (s, e) => s + (e['balance'] as double)));
    final cogsTotal = _roundBhd(cogsList.fold(0.0, (s, e) => s + (e['balance'] as double)));
    final opexTotal = _roundBhd(opexList.fold(0.0, (s, e) => s + (e['balance'] as double)));
    final grossProfit = _roundBhd(revTotal - cogsTotal);
    final netProfit = _roundBhd(grossProfit - opexTotal);

    return {
      'revenue': {'accounts': revList, 'total': revTotal},
      'costOfGoodsSold': {'accounts': cogsList, 'total': cogsTotal},
      'operatingExpenses': {'accounts': opexList, 'total': opexTotal},
      'grossProfit': grossProfit,
      'grossMarginPercentage': revTotal > 0 ? (grossProfit / revTotal) * 100 : 0.0,
      'netProfit': netProfit,
      'netProfitMarginPercentage': revTotal > 0 ? (netProfit / revTotal) * 100 : 0.0,
    };
  }

  Map<String, dynamic> buildLocalBalanceSheet() {
    List<Map<String, dynamic>> mapCat(String prefix) =>
        chartOfAccounts
            .where((a) => a.category.toLowerCase().startsWith(prefix))
            .map((a) {
              final rounded = _roundBhd(a.currentBalance);
              return {
                'code': a.code,
                'name': a.name,
                'amount': rounded,
                'balance': rounded,
              };
            })
            .toList();

    final assets = mapCat('asset');
    final liabilities = mapCat('liab');
    final equity = mapCat('equit');
    final pl = buildLocalProfitAndLoss();
    final netEarnings = (pl['netProfit'] as double?) ?? 0.0;

    final assetTotal = _roundBhd(assets.fold(0.0, (s, e) => s + (e['balance'] as double)));
    final liabTotal = _roundBhd(liabilities.fold(0.0, (s, e) => s + (e['balance'] as double)));
    final baseEquity = _roundBhd(equity.fold(0.0, (s, e) => s + (e['balance'] as double)));
    final totalLiabEq = _roundBhd(liabTotal + baseEquity + netEarnings);

    return {
      'asOfDate': DateFormat('yyyy-MM-dd').format(DateTime.now()),
      'assets': {'accounts': assets, 'total': assetTotal},
      'liabilities': {'accounts': liabilities, 'total': liabTotal},
      'equity': {
        'accounts': equity,
        'baseEquity': baseEquity,
        'currentPeriodEarnings': netEarnings,
      },
      'totalLiabilitiesAndEquity': totalLiabEq,
      'isBalanced': (assetTotal - totalLiabEq).abs() < 0.01,
    };
  }

  Map<String, dynamic> buildLocalTrialBalance() {
    double totalDebits = 0.0;
    double totalCredits = 0.0;
    final rows = chartOfAccounts.map((a) {
      final isDebitNormal = a.normalBalance.toUpperCase() == 'DEBIT';
      final deb = _roundBhd(isDebitNormal ? (a.currentBalance >= 0 ? a.currentBalance : 0.0) : (a.currentBalance < 0 ? -a.currentBalance : 0.0));
      final cred = _roundBhd(!isDebitNormal ? (a.currentBalance >= 0 ? a.currentBalance : 0.0) : (a.currentBalance < 0 ? -a.currentBalance : 0.0));
      totalDebits = _roundBhd(totalDebits + deb);
      totalCredits = _roundBhd(totalCredits + cred);
      return {
        'code': a.code,
        'name': a.name,
        'category': a.category,
        'debitBalance': deb,
        'creditBalance': cred,
      };
    }).toList();

    return {
      'asOfDate': DateFormat('yyyy-MM-dd').format(DateTime.now()),
      'accounts': rows,
      'totalDebits': totalDebits,
      'totalCredits': totalCredits,
      'isBalanced': (totalDebits - totalCredits).abs() < 0.01,
    };
  }

  /// Computes an offline-capable Dashboard KPI snapshot from local Chart of Accounts,
  /// POS sales, and inventory cache when the backend analytics endpoint is unreachable.
  OwnerDashboardSummary buildLocalDashboardSummary() {
    final pl = buildLocalProfitAndLoss();
    final rev = (pl['revenue'] as Map<String, dynamic>?)?['total'] as double? ?? 0.0;
    final cogs = (pl['costOfGoodsSold'] as Map<String, dynamic>?)?['total'] as double? ?? 0.0;
    final opex = (pl['operatingExpenses'] as Map<String, dynamic>?)?['total'] as double? ?? 0.0;
    final grossProfit = (pl['grossProfit'] as double?) ?? 0.0;
    final netProfit = (pl['netProfit'] as double?) ?? 0.0;

    double acctBalance(String code) => _roundBhd(
          chartOfAccounts
              .where((a) => a.code == code)
              .fold(0.0, (sum, a) => sum + a.currentBalance),
        );

    final cash = acctBalance('1010');
    final bank = acctBalance('1020');
    final petty = acctBalance('1030');
    final paymentBreakdown = <String, double>{};
    double grossSales = 0.0;
    for (final s in posSales) {
      final total = _roundBhd(double.tryParse('${s['total'] ?? 0}') ?? 0.0);
      grossSales = _roundBhd(grossSales + total);
      final payments = s['payments'];
      if (payments is List) {
        for (final p in payments.whereType<Map>()) {
          final method = (p['paymentMethod'] ?? p['method'] ?? 'CASH').toString();
          final amt = _roundBhd(double.tryParse('${p['amount'] ?? 0}') ?? 0.0);
          if (amt > 0) {
            paymentBreakdown[method] = _roundBhd((paymentBreakdown[method] ?? 0.0) + amt);
          }
        }
      }
    }

    return OwnerDashboardSummary(
      grossRevenue: rev,
      costOfGoodsSold: cogs,
      grossProfit: grossProfit,
      grossMarginPercentage: (pl['grossMarginPercentage'] as double?) ?? 0.0,
      operatingExpenses: opex,
      netProfit: netProfit,
      netProfitMarginPercentage: (pl['netProfitMarginPercentage'] as double?) ?? 0.0,
      cashOnHand: cash,
      bankBalance: bank,
      pettyCash: petty,
      totalCashLiquidity: _roundBhd(cash + bank + petty),
      accountsReceivable: acctBalance('1200'),
      accountsPayable: acctBalance('2010'),
      vatPayable: acctBalance('2100'),
      inventoryValuation: acctBalance('1300'),
      salesCount: posSales.length,
      grossSales: grossSales,
      averageOrderValue: posSales.isNotEmpty ? _roundBhd(grossSales / posSales.length) : 0.0,
      lowStockItemsCount: products.where((p) => p.isLowStock).length,
      paymentBreakdown: paymentBreakdown,
      topSellingProducts: dashboardSummary.topSellingProducts,
    );
  }

  Future<void> loadDashboard({String timeframe = 'this_month'}) async {
    if (!hasLoadedDashboard &&
        (chartOfAccounts.isNotEmpty || invoices.isNotEmpty || posSales.isNotEmpty)) {
      dashboardSummary = buildLocalDashboardSummary();
      hasLoadedDashboard = true;
      notifyListeners();
    }
    final res = await _safeFetch(
      () => apiClient.getJson('/api/v1/analytics/owner-dashboard', query: {'timeframe': timeframe}),
    );
    if (res != null) {
      dashboardSummary = OwnerDashboardSummary.fromJson(res);
      hasLoadedDashboard = true;
      notifyListeners();
    } else if (chartOfAccounts.isNotEmpty || posSales.isNotEmpty) {
      dashboardSummary = buildLocalDashboardSummary();
      hasLoadedDashboard = true;
      notifyListeners();
    }
  }

  Future<void> loadProductsAndInventory() async {
    isLoadingInventory = true;
    notifyListeners();
    try {
      final compId = authService.currentCompany?.id ?? '';
      if (compId.isNotEmpty && products.isEmpty) {
        final cached = await Future.wait([
          _safeLocalLoad('products', () => LocalRepository.loadProducts(compId), <ProductModel>[]),
          _safeLocalLoad('categories', () => LocalRepository.loadCategories(compId), <ProductCategoryModel>[]),
          _safeLocalLoad('suppliers', () => LocalRepository.loadSuppliers(compId), <SupplierModel>[]),
          _safeLocalLoad('stockMovements', () => LocalRepository.loadStockMovements(compId), <StockMovementModel>[]),
        ]);
        final p = cached[0] as List<ProductModel>;
        final c = cached[1] as List<ProductCategoryModel>;
        final s = cached[2] as List<SupplierModel>;
        final m = cached[3] as List<StockMovementModel>;
        if (p.isNotEmpty) products = p;
        if (c.isNotEmpty) productCategories = c;
        if (s.isNotEmpty) suppliers = s;
        if (m.isNotEmpty) stockMovements = m;
        if (p.isNotEmpty || c.isNotEmpty || s.isNotEmpty || m.isNotEmpty) {
          notifyListeners();
        }
      }

      final results = await Future.wait([
        _safeFetch(() => apiClient.getJson('/api/v1/products')),
        _safeFetch(() => apiClient.getJson('/api/v1/inventory/categories')),
        _safeFetch(() => apiClient.getJson('/api/v1/suppliers')),
        _safeFetch(() => apiClient.getJson('/api/v1/inventory/movements')),
      ]);

      bool updated = false;
      if (results[0]?['products'] is List) {
        products = (results[0]!['products'] as List)
            .whereType<Map<String, dynamic>>()
            .map(ProductModel.fromJson)
            .toList();
        updated = true;
      }
      if (results[1]?['categories'] is List) {
        productCategories = (results[1]!['categories'] as List)
            .whereType<Map<String, dynamic>>()
            .map(ProductCategoryModel.fromJson)
            .toList();
        updated = true;
      }
      if (results[2]?['suppliers'] is List) {
        suppliers = (results[2]!['suppliers'] as List)
            .whereType<Map<String, dynamic>>()
            .map(SupplierModel.fromJson)
            .toList();
        updated = true;
      }
      if (results[3]?['movements'] is List) {
        stockMovements = (results[3]!['movements'] as List)
            .whereType<Map<String, dynamic>>()
            .map(StockMovementModel.fromJson)
            .toList();
        updated = true;
      }
      if (compId.isNotEmpty && updated) {
        if (products.isNotEmpty || results[0]?['products'] is List) {
          unawaited(LocalRepository.saveProducts(products, compId, pruneMissing: true));
        }
        if (productCategories.isNotEmpty) unawaited(LocalRepository.saveCategories(productCategories, compId));
        if (suppliers.isNotEmpty) unawaited(LocalRepository.saveSuppliers(suppliers, compId));
        if (stockMovements.isNotEmpty || results[3]?['movements'] is List) {
          unawaited(LocalRepository.saveStockMovements(stockMovements, compId, pruneMissing: true));
        }
      }
      if (updated) notifyListeners();
    } finally {
      isLoadingInventory = false;
      notifyListeners();
    }
  }

  Future<void> loadAccounting() async {
    isLoadingAccounting = true;
    notifyListeners();
    try {
      final compId = authService.currentCompany?.id ?? '';
      if (compId.isNotEmpty && (chartOfAccounts.isEmpty || journalEntries.isEmpty)) {
        final localAccs = await _safeLocalLoad('accounts', () => LocalRepository.loadAccounts(compId), <AccountModel>[]);
        final localJournals = await _safeLocalLoad('journals', () => LocalRepository.loadJournalEntries(compId), <JournalEntryModel>[]);
        if (chartOfAccounts.isEmpty && localAccs.isNotEmpty) chartOfAccounts = localAccs;
        if (journalEntries.isEmpty && localJournals.isNotEmpty) journalEntries = localJournals;
        if (localAccs.isNotEmpty || localJournals.isNotEmpty) notifyListeners();
      }

      final results = await Future.wait([
        _safeFetch(() => apiClient.getJson('/api/v1/accounting/accounts')),
        _safeFetch(() => apiClient.getJson('/api/v1/accounting/journals?limit=200&offset=0')),
        _safeFetch(() => apiClient.getJson('/api/v1/reconciliations')),
        _safeFetch(() => apiClient.getJson('/api/v1/accounting/groups/tree')),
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
      final rawEntries = (results[1]?['entries'] ?? results[1]?['journals']) as List?;
      if (rawEntries != null) {
        final loaded = rawEntries
            .whereType<Map<String, dynamic>>()
            .map(JournalEntryModel.fromJson)
            .toList();
        final totalCount = (results[1]?['total'] as num?)?.toInt() ?? loaded.length;
        // Fetch remaining pages cleanly within backend clampPagination(maxLimit=200) DoS bounds
        int offset = loaded.length;
        int pageGuard = 0;
        while (loaded.length < totalCount && offset < 2000 && pageGuard < 10) {
          pageGuard++;
          final nextPage = await _safeFetch(
            () => apiClient.getJson('/api/v1/accounting/journals?limit=200&offset=$offset'),
          );
          final nextRaw = (nextPage?['entries'] ?? nextPage?['journals']) as List?;
          if (nextRaw == null || nextRaw.isEmpty) break;
          final parsedPage = nextRaw
              .whereType<Map<String, dynamic>>()
              .map(JournalEntryModel.fromJson)
              .toList();
          loaded.addAll(parsedPage);
          offset += parsedPage.length;
          if (parsedPage.length < 200) break;
        }
        journalEntries = loaded;
        if (compId.isNotEmpty) {
          final outboxEmpty = !LocalDatabase.isInitialized || (await OutboxRepository.getPendingCount()) == 0;
          unawaited(LocalRepository.saveJournalEntries(journalEntries, compId, pruneLocalPlaceholders: outboxEmpty));
        }
        updated = true;
      }
      if (results[2]?['reconciliations'] is List) {
        bankReconciliations = (results[2]!['reconciliations'] as List)
            .whereType<Map<String, dynamic>>()
            .map(BankReconciliationModel.fromJson)
            .toList();
        if (compId.isNotEmpty) unawaited(LocalRepository.saveBankReconciliations(bankReconciliations, compId));
        updated = true;
      }
      if (results[3]?['groups'] is List) {
        accountHierarchy = AccountHierarchyTreeModel.fromJson(results[3]!);
        if (compId.isNotEmpty) unawaited(LocalRepository.saveAccountHierarchy(accountHierarchy!, compId));
        updated = true;
      }
      if (updated) notifyListeners();
    } finally {
      isLoadingAccounting = false;
      notifyListeners();
    }
  }

  /// Fast single-record Journal Entry lookup (avoids downloading all 200+ journals on cold cache).
  Future<JournalEntryModel?> fetchLinkedJournalEntry({
    String? journalEntryId,
    String? searchQuery,
  }) async {
    if (journalEntryId != null && journalEntryId.isNotEmpty) {
      final local = journalEntries.where((j) => j.id == journalEntryId).firstOrNull;
      if (local != null) return local;
      final res = await _safeFetch(() => apiClient.getJson('/api/v1/accounting/journals/$journalEntryId'));
      if (res?['entry'] is Map<String, dynamic>) {
        final parsed = JournalEntryModel.fromJson(res!['entry'] as Map<String, dynamic>);
        final idx = journalEntries.indexWhere((j) => j.id == parsed.id);
        if (idx >= 0) {
          journalEntries[idx] = parsed;
        } else {
          journalEntries.insert(0, parsed);
        }
        notifyListeners();
        return parsed;
      }
    }
    if (searchQuery != null && searchQuery.isNotEmpty) {
      final local = journalEntries.where((j) => j.description.contains(searchQuery)).firstOrNull;
      if (local != null) return local;
      final res = await _safeFetch(
        () => apiClient.getJson('/api/v1/accounting/journals', query: {'search': searchQuery, 'limit': '1'}),
      );
      final raw = (res?['entries'] ?? res?['journals']) as List?;
      if (raw != null && raw.isNotEmpty && raw.first is Map<String, dynamic>) {
        final parsed = JournalEntryModel.fromJson(raw.first as Map<String, dynamic>);
        final idx = journalEntries.indexWhere((j) => j.id == parsed.id);
        if (idx >= 0) {
          journalEntries[idx] = parsed;
        } else {
          journalEntries.insert(0, parsed);
        }
        notifyListeners();
        return parsed;
      }
    }
    return null;
  }

  Future<void> loadInvoicingAndCustomers() async {
    final compId = authService.currentCompany?.id ?? '';
    if (compId.isNotEmpty && invoices.isEmpty) {
      final cached = await Future.wait<dynamic>([
        _safeLocalLoad('invoices', () => LocalRepository.loadInvoices(compId), <InvoiceModel>[]),
        _safeLocalLoad('customers', () => LocalRepository.loadCustomers(compId), <CustomerModel>[]),
        _safeLocalLoad('creditNotes', () => LocalRepository.loadCreditNotes(compId), <CreditNoteModel>[]),
        _safeLocalLoad('estimates', () => LocalRepository.loadEstimates(compId), <EstimateModel>[]),
        _safeLocalLoad('deliveryNotes', () => LocalRepository.loadDeliveryNotes(compId), <DeliveryNoteModel>[]),
        _safeLocalLoad('receiptVouchers', () => LocalRepository.loadReceiptVouchers(compId), <ReceiptVoucherModel>[]),
        _safeLocalLoad('paymentVouchers', () => LocalRepository.loadPaymentVouchers(compId), <PaymentVoucherModel>[]),
      ]);
      final inv = cached[0] as List<InvoiceModel>;
      final cust = cached[1] as List<CustomerModel>;
      final cn = cached[2] as List<CreditNoteModel>;
      final est = cached[3] as List<EstimateModel>;
      final dn = cached[4] as List<DeliveryNoteModel>;
      final rv = cached[5] as List<ReceiptVoucherModel>;
      final pv = cached[6] as List<PaymentVoucherModel>;
      if (inv.isNotEmpty) invoices = inv;
      if (cust.isNotEmpty) customers = cust;
      if (cn.isNotEmpty) creditNotes = cn;
      if (est.isNotEmpty) estimates = est;
      if (dn.isNotEmpty) deliveryNotes = dn;
      if (rv.isNotEmpty) receiptVouchers = rv;
      if (pv.isNotEmpty) paymentVouchers = pv;
      if (inv.isNotEmpty || cust.isNotEmpty || cn.isNotEmpty || est.isNotEmpty) {
        notifyListeners();
      }
    }

    // Never allow a background/triggered GET /invoices to overwrite unpushed local-first
    // invoices before SyncEngine flushes them to Postgres.
    if (LocalDatabase.isInitialized) {
      if (syncEngine.status == SyncStatus.syncing ||
          syncEngine.pendingCount > 0 ||
          await OutboxRepository.getPendingCount() > 0) {
        await syncEngine.syncNow();
      }
    }

    final results = await Future.wait([
      _safeFetch(() => apiClient.getJson('/api/v1/invoices')),
      _safeFetch(() => apiClient.getJson('/api/v1/customers')),
      _safeFetch(() => apiClient.getJson('/api/v1/credit-notes')),
      _safeFetch(() => apiClient.getJson('/api/v1/estimates')),
      _safeFetch(() => apiClient.getJson('/api/v1/delivery-notes')),
      _safeFetch(() => apiClient.getJson('/api/v1/vouchers')),
      _safeFetch(() => apiClient.getJson('/api/v1/parties?role=ALL&includeInactive=true')),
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
    if (results[2]?['creditNotes'] is List) {
      creditNotes = (results[2]!['creditNotes'] as List)
          .whereType<Map<String, dynamic>>()
          .map(CreditNoteModel.fromJson)
          .toList();
    }
    if (results[3]?['estimates'] is List) {
      estimates = (results[3]!['estimates'] as List)
          .whereType<Map<String, dynamic>>()
          .map(EstimateModel.fromJson)
          .toList();
    }
    if (results[4]?['deliveryNotes'] is List) {
      deliveryNotes = (results[4]!['deliveryNotes'] as List)
          .whereType<Map<String, dynamic>>()
          .map(DeliveryNoteModel.fromJson)
          .toList();
    }
    if (results[5]?['receiptVouchers'] is List) {
      receiptVouchers = (results[5]!['receiptVouchers'] as List)
          .whereType<Map<String, dynamic>>()
          .map(ReceiptVoucherModel.fromJson)
          .toList();
    }
    if (results[5]?['paymentVouchers'] is List) {
      paymentVouchers = (results[5]!['paymentVouchers'] as List)
          .whereType<Map<String, dynamic>>()
          .map(PaymentVoucherModel.fromJson)
          .toList();
    }
    if (results[6]?['parties'] is List) {
      parties = (results[6]!['parties'] as List)
          .whereType<Map<String, dynamic>>()
          .map(PartyModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.saveParties(parties, compId));
    }
    if (compId.isNotEmpty) {
      if (invoices.isNotEmpty) unawaited(LocalRepository.saveInvoices(invoices, compId));
      if (customers.isNotEmpty) unawaited(LocalRepository.saveCustomers(customers, compId));
      if (creditNotes.isNotEmpty) unawaited(LocalRepository.saveCreditNotes(creditNotes, compId));
      if (estimates.isNotEmpty) unawaited(LocalRepository.saveEstimates(estimates, compId));
      if (deliveryNotes.isNotEmpty) unawaited(LocalRepository.saveDeliveryNotes(deliveryNotes, compId));
      if (receiptVouchers.isNotEmpty) unawaited(LocalRepository.saveReceiptVouchers(receiptVouchers, compId));
      if (paymentVouchers.isNotEmpty) unawaited(LocalRepository.savePaymentVouchers(paymentVouchers, compId));
    }
    notifyListeners();
  }

  Future<void> loadPurchases() async {
    final compId = authService.currentCompany?.id ?? '';
    if (compId.isNotEmpty && purchaseBills.isEmpty) {
      final localPurchases = await LocalRepository.loadPurchases(compId);
      final localPos = await LocalRepository.loadPurchaseOrders(compId);
      final localCredits = await LocalRepository.loadVendorCredits(compId);
      final localPvs = await LocalRepository.loadPaymentVouchers(compId);
      if (localPurchases.isNotEmpty) purchaseBills = localPurchases;
      if (localPos.isNotEmpty) purchaseOrders = localPos;
      if (localCredits.isNotEmpty) vendorCredits = localCredits;
      if (localPvs.isNotEmpty) paymentVouchers = localPvs;
      if (localPurchases.isNotEmpty || localPos.isNotEmpty || localCredits.isNotEmpty || localPvs.isNotEmpty) {
        notifyListeners();
      }
    }

    final results = await Future.wait([
      _safeFetch(() => apiClient.getJson('/api/v1/purchases')),
      _safeFetch(() => apiClient.getJson('/api/v1/vendor-credits')),
      _safeFetch(() => apiClient.getJson('/api/v1/purchase-orders')),
      _safeFetch(() => apiClient.getJson('/api/v1/vouchers')),
      _safeFetch(() => apiClient.getJson('/api/v1/parties?role=ALL&includeInactive=true')),
    ]);
    bool updated = false;
    if (results[0]?['bills'] is List) {
      purchaseBills = (results[0]!['bills'] as List)
          .whereType<Map<String, dynamic>>()
          .map(PurchaseBillModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.savePurchases(purchaseBills, compId));
      updated = true;
    }
    if (results[1]?['vendorCredits'] is List) {
      vendorCredits = (results[1]!['vendorCredits'] as List)
          .whereType<Map<String, dynamic>>()
          .map(VendorCreditModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.saveVendorCredits(vendorCredits, compId));
      updated = true;
    }
    if (results[2]?['purchaseOrders'] is List) {
      purchaseOrders = (results[2]!['purchaseOrders'] as List)
          .whereType<Map<String, dynamic>>()
          .map(PurchaseOrderModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.savePurchaseOrders(purchaseOrders, compId));
      updated = true;
    }
    if (results[3]?['paymentVouchers'] is List) {
      paymentVouchers = (results[3]!['paymentVouchers'] as List)
          .whereType<Map<String, dynamic>>()
          .map(PaymentVoucherModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.savePaymentVouchers(paymentVouchers, compId));
      updated = true;
    }
    if (results[4]?['parties'] is List) {
      parties = (results[4]!['parties'] as List)
          .whereType<Map<String, dynamic>>()
          .map(PartyModel.fromJson)
          .toList();
      if (compId.isNotEmpty) unawaited(LocalRepository.saveParties(parties, compId));
      updated = true;
    }
    if (updated) notifyListeners();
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

    // Push pending local expense/category mutations first so a manual refresh
    // does not overwrite unsynced local records with stale server state.
    List<OutboxMutation> pendingMutations = const [];
    if (LocalDatabase.isInitialized && compId.isNotEmpty) {
      if (await OutboxRepository.getPendingCount() > 0) {
        await syncEngine.syncNow();
      }
      pendingMutations = await OutboxRepository.getPendingMutations(limit: 200);
    }

    final results = await Future.wait([
      _safeFetch(() => apiClient.getJson('/api/v1/expenses')),
      _safeFetch(() => apiClient.getJson('/api/v1/expenses/categories')),
      _safeFetch(() => apiClient.getJson('/api/v1/expenses/recurring')),
    ]);

    if (results[0]?['expenses'] is List) {
      var fetched = (results[0]!['expenses'] as List)
          .whereType<Map<String, dynamic>>()
          .map(ExpenseModel.fromJson)
          .toList();

      if (LocalDatabase.isInitialized && compId.isNotEmpty && pendingMutations.isNotEmpty) {
        final pendingDeletes = pendingMutations
            .where((m) => m.companyId == compId && m.entityType == 'EXPENSE_DELETE')
            .map((m) => m.entityId)
            .toSet();
        final pendingUpserts = pendingMutations
            .where((m) =>
                m.companyId == compId &&
                (m.entityType == 'EXPENSE' || m.entityType == 'EXPENSE_UPDATE'))
            .map((m) => m.entityId)
            .toSet();

        if (pendingDeletes.isNotEmpty) {
          fetched = fetched.where((e) => !pendingDeletes.contains(e.id)).toList();
        }
        if (pendingUpserts.isNotEmpty) {
          final localExps = await LocalRepository.loadExpenses(compId);
          final localById = {for (final e in localExps) e.id: e};
          final fetchedIds = fetched.map((e) => e.id).toSet();
          fetched = fetched.map((e) => pendingUpserts.contains(e.id) ? (localById[e.id] ?? e) : e).toList();
          for (final id in pendingUpserts) {
            if (!fetchedIds.contains(id) && localById.containsKey(id)) {
              fetched.insert(0, localById[id]!);
            }
          }
        }
      }

      expenses = fetched;
      if (compId.isNotEmpty) unawaited(LocalRepository.saveExpenses(expenses, compId));
    }
    if (results[1]?['categories'] is List) {
      final fetchedCats = (results[1]!['categories'] as List)
          .whereType<Map<String, dynamic>>()
          .map(ExpenseCategoryModel.fromJson)
          .toList();
      if (LocalDatabase.isInitialized && compId.isNotEmpty) {
        final pendingCatIds = pendingMutations
            .where((m) => m.companyId == compId && m.entityType == 'EXPENSE_CATEGORY')
            .map((m) => m.entityId)
            .toSet();
        if (pendingCatIds.isNotEmpty) {
          final fetchedCatIds = fetchedCats.map((c) => c.id).toSet();
          final localCats = await LocalRepository.loadExpenseCategories(compId);
          for (final c in localCats) {
            if (pendingCatIds.contains(c.id) && !fetchedCatIds.contains(c.id)) {
              fetchedCats.add(c);
            }
          }
        }
      }
      expenseCategories = fetchedCats;
      if (compId.isNotEmpty && expenseCategories.isNotEmpty) {
        unawaited(LocalRepository.saveExpenseCategories(expenseCategories, compId));
      }
    }
    if (results[2]?['recurringExpenses'] is List) {
      recurringExpenses = (results[2]!['recurringExpenses'] as List)
          .whereType<Map<String, dynamic>>()
          .map(RecurringExpenseModel.fromJson)
          .toList();
      if (compId.isNotEmpty && recurringExpenses.isNotEmpty) {
        unawaited(LocalRepository.saveRecurringExpenses(recurringExpenses, compId));
      }
    } else if (results[2]?['recurring'] is List) {
      recurringExpenses = (results[2]!['recurring'] as List)
          .whereType<Map<String, dynamic>>()
          .map(RecurringExpenseModel.fromJson)
          .toList();
      if (compId.isNotEmpty && recurringExpenses.isNotEmpty) {
        unawaited(LocalRepository.saveRecurringExpenses(recurringExpenses, compId));
      }
    }
    notifyListeners();
  }

  Future<void> loadTeamAndRbac() async {
    final compId = authService.currentCompany?.id ?? '';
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
      if (compId.isNotEmpty && members.isNotEmpty) {
        unawaited(LocalRepository.saveMembers(members, compId, pruneMissing: true));
      }
    }
    if (results[1]?['roles'] is List) {
      roles = (results[1]!['roles'] as List)
          .whereType<Map<String, dynamic>>()
          .map(RoleModel.fromJson)
          .toList();
      if (compId.isNotEmpty && roles.isNotEmpty) {
        unawaited(LocalRepository.saveRoles(roles, compId));
      }
    }

    final rawPerms = results[2]?['categories'] ?? results[2]?['permissions'] ?? results[2]?['grouped'];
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
      if (cats.isNotEmpty) permissionCatalog = cats;
    } else if (rawPerms is List) {
      final Map<String, List<PermissionItem>> grouped = {};
      for (final p in rawPerms.whereType<Map<String, dynamic>>()) {
        final cat = p['category']?.toString() ?? 'General';
        grouped.putIfAbsent(cat, () => []).add(PermissionItem.fromJson(p));
      }
      final cats = grouped.entries
          .map((e) => PermissionCategory(key: e.key.toLowerCase(), title: e.key, items: e.value))
          .toList();
      if (cats.isNotEmpty) permissionCatalog = cats;
    }
    notifyListeners();
  }

  Future<void> loadAuditLogs() async {
    final compId = authService.currentCompany?.id ?? '';
    final res = await _safeFetch(() => apiClient.getJson('/api/v1/audit/logs', query: {'limit': '100'}));
    if (res?['logs'] is List) {
      activityLogs = (res!['logs'] as List)
          .whereType<Map<String, dynamic>>()
          .map(ActivityLogModel.fromJson)
          .toList();
      if (compId.isNotEmpty && activityLogs.isNotEmpty) {
        unawaited(LocalRepository.saveActivityLogs(activityLogs, compId));
      }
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
          posSales = List<Map<String, dynamic>>.from(local);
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

  Future<List<Map<String, dynamic>>> fetchPosSales({int limit = 50}) async {
    try {
      if (LocalDatabase.isInitialized && await OutboxRepository.getPendingCount() > 0) {
        await syncEngine.syncNow();
      }
      final res = await apiClient.getJson('/api/v1/pos/sales?limit=$limit');
      final raw = res['sales'];
      final serverSales = raw is List ? raw.whereType<Map<String, dynamic>>().toList() : <Map<String, dynamic>>[];
      // Include any local offline POS sales not yet pushed to cloud
      final serverReceipts = serverSales.map((s) => s['receiptNumber']?.toString()).toSet();
      final localOnly = posSales.where((s) => !serverReceipts.contains(s['receiptNumber']?.toString())).toList();
      return [...localOnly, ...serverSales];
    } catch (_) {
      return List<Map<String, dynamic>>.from(posSales);
    }
  }

  Future<({bool success, String message, double refundTotal, String? journalEntryNumber})> refundPosSale(
    String saleId,
    Map<String, dynamic> body,
  ) async {
    try {
      final res = await apiClient.postJson('/api/v1/pos/sales/$saleId/refund', body);
      final refundTotal = (res['refundTotal'] as num?)?.toDouble() ?? 0.0;
      final jeNum = res['journalEntryNumber']?.toString();
      final status = res['status']?.toString() ?? 'REFUNDED';
      final receiptNum = (res['sale'] is Map ? (res['sale'] as Map)['receiptNumber']?.toString() : null);

      if (receiptNum != null) {
        final idx = invoices.indexWhere((i) => i.invoiceNumber == receiptNum);
        if (idx >= 0) {
          final old = invoices[idx];
          final nextPaid = (old.paidAmount - refundTotal).clamp(0.0, old.totalAmount);
          invoices[idx] = InvoiceModel(
            id: old.id,
            invoiceNumber: old.invoiceNumber,
            invoiceType: old.invoiceType,
            customerId: old.customerId,
            customerName: old.customerName,
            issueDate: old.issueDate,
            dueDate: old.dueDate,
            paymentTerms: old.paymentTerms,
            subtotal: old.subtotal,
            taxAmount: old.taxAmount,
            totalAmount: old.totalAmount,
            paidAmount: nextPaid,
            status: status == 'REFUNDED' ? 'Cancelled' : old.status,
            notes: old.notes,
            lines: old.lines,
            isReadOnlyEntry: old.isReadOnlyEntry,
            templateFamily: old.templateFamily,
            isTaxInclusive: old.isTaxInclusive,
            customerNotes: old.customerNotes,
            termsAndConditions: old.termsAndConditions,
            orderNumber: old.orderNumber,
            subject: old.subject,
          );
        }
      }

      notifyListeners();
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.inventory);
      dataRefreshNotifier.notify(RefreshDomain.accounting);

      unawaited(
        Future.wait([
          loadInvoicingAndCustomers(),
          loadProductsAndInventory(),
          loadAccounting(),
          loadDashboard(),
        ]),
      );

      return (
        success: true,
        message: 'Refunded ${refundTotal.toStringAsFixed(3)} BHD${jeNum != null ? ' ($jeNum)' : ''}.',
        refundTotal: refundTotal,
        journalEntryNumber: jeNum,
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message, refundTotal: 0.0, journalEntryNumber: null);
    }
  }

  Future<({bool success, String message, Map<String, dynamic>? sale})> checkoutPos({
    required List<CartItemModel> items,
    required List<Map<String, dynamic>> payments,
    String? customerId,
    double discountTotal = 0.0,
  }) async {
    final companyId = authService.currentCompany?.id ?? '';

    // Compute BHD-rounded net subtotal, normalized VAT, and grand total cleanly
    final subtotal = _roundBhd(items.fold(0.0, (sum, i) => sum + i.lineSubtotal));
    final taxTotal = _roundBhd(items.fold(0.0, (sum, i) => sum + i.vatAmount));
    final total = _roundBhd((subtotal + taxTotal - discountTotal).clamp(0.0, 99999999.0));
    final paymentSummary = payments.map((p) => p['method']?.toString() ?? 'CASH').join(', ');

    // -----------------------------------------------------------------------
    // PATH 1: LOCAL-FIRST ZERO-LAG EXECUTION (< 5ms on SQLite WAL)
    // -----------------------------------------------------------------------
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      try {
        final saleId = _nextOutboxUuid();
        final outboxId = _nextOutboxUuid();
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
                    'taxRate': i.product.taxRate / 100.0,
                    'lineTotal': i.lineTotal,
                  })
              .toList(),
          'lines': items
              .map((i) => {
                    'productId': i.product.id,
                    'quantity': i.quantity,
                    'unitPrice': i.product.sellingPrice,
                    'taxRate': i.product.taxRate / 100.0,
                    'lineTotal': i.lineTotal,
                    'product': {'id': i.product.id, 'name': i.product.name},
                  })
              .toList(),
          'isOffline': !syncEngine.isOnline,
        };
        posSales.insert(0, saleResult);

        // 3a. Immediately reflect the POS Receipt (REC-*) in Invoices & local SQLite
        final nowLocal = DateTime.now();
        final custObj = customerId != null && customerId.isNotEmpty
            ? customers.where((c) => c.id == customerId).firstOrNull
            : null;
        final creditPaid = payments
            .where((p) => (p['method'] ?? '').toString().toUpperCase() == 'CREDIT')
            .fold<double>(0.0, (s, p) => s + ((p['amount'] as num?)?.toDouble() ?? 0.0));
        final immediatePaid = (total - creditPaid).clamp(0.0, total);
        final localPosInvoice = InvoiceModel(
          id: saleId,
          invoiceNumber: receiptNumber,
          invoiceType: 'SALES',
          categoryLabel: 'Sales / POS',
          customerId: customerId,
          customerName: custObj?.name ?? 'Walk-in Customer',
          issueDate: nowLocal,
          dueDate: nowLocal,
          subtotal: subtotal,
          taxAmount: taxTotal,
          totalAmount: total,
          paidAmount: immediatePaid,
          status: creditPaid <= 0
              ? 'Paid'
              : (immediatePaid > 0 ? 'Partially Paid' : 'Issued'),
          notes: creditPaid > 0 ? 'POS Sale (Customer Tab)' : 'POS Receipt',
          isReadOnlyEntry: true,
          lines: items
              .map((c) => InvoiceLineModel(
                    productId: c.product.id,
                    description: c.product.name,
                    quantity: c.quantity.toDouble(),
                    unitPrice: c.product.sellingPrice,
                    vatTreatment: c.product.taxRate > 0 ? 'standard' : 'zero',
                  ))
              .toList(),
        );
        invoices.insert(0, localPosInvoice);
        unawaited(LocalRepository.saveInvoices([localPosInvoice], companyId));

        // 3b. Immediate Local Double-Entry Journal + T-Account Balance Update
        final roundSub = _roundBhd((subtotal - discountTotal).clamp(0.0, 99999999.0));
        final roundTax = _roundBhd(taxTotal);
        final roundTot = _roundBhd(roundSub + roundTax);
        double cashAmt = 0.0;
        double bankAmt = 0.0;
        double creditAmt = 0.0;
        for (final p in payments) {
          final m = (p['method'] ?? 'CASH').toString().toUpperCase();
          final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
          if (m == 'CASH') {
            cashAmt += amt;
          } else if (m == 'CREDIT' || m == 'TAB') {
            creditAmt += amt;
          } else {
            bankAmt += amt;
          }
        }
        if ((cashAmt + bankAmt + creditAmt) <= 0.0 && roundTot > 0) {
          cashAmt = roundTot;
        }
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'POS Sale $receiptNumber',
          sourceTransaction: 'POS_SALE',
          lines: [
            if (cashAmt > 0) (accountCode: '1010', debit: cashAmt, credit: 0.0, lineDesc: 'Cash collected $receiptNumber'),
            if (bankAmt > 0) (accountCode: '1020', debit: bankAmt, credit: 0.0, lineDesc: 'Bank/Card $receiptNumber'),
            if (creditAmt > 0) (accountCode: '1200', debit: creditAmt, credit: 0.0, lineDesc: 'Customer AR $receiptNumber'),
            if (roundSub > 0) (accountCode: '4010', debit: 0.0, credit: roundSub, lineDesc: 'Product sales $receiptNumber'),
            if (roundTax > 0) (accountCode: '2100', debit: 0.0, credit: roundTax, lineDesc: 'VAT output 10% $receiptNumber'),
          ],
        );
        final cogsTotal = _roundBhd(items.fold(0.0, (s, c) => s + (c.product.purchaseCost * c.quantity)));
        if (cogsTotal > 0) {
          await _applyLocalJournalPosting(
            companyId: companyId,
            description: 'COGS Inventory Relief $receiptNumber',
            sourceTransaction: 'COGS',
            lines: [
              (accountCode: '5010', debit: cogsTotal, credit: 0.0, lineDesc: 'Cost of goods sold $receiptNumber'),
              (accountCode: '1300', debit: 0.0, credit: cogsTotal, lineDesc: 'Inventory relief $receiptNumber'),
            ],
          );
        }

        notifyListeners();

        // Push POS checkout immediately in background when online so Returns & cloud stay in sync
        unawaited(syncEngine.refreshPendingCount());
        if (syncEngine.isOnline) {
          unawaited(
            syncEngine.syncNow().then((_) => loadInvoicingAndCustomers()),
          );
        }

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
    final companyId = authService.currentCompany?.id ?? '';
    final trimmed = name.trim();
    final catId = _nextOutboxUuid();
    final localCategory = ProductCategoryModel(
      id: catId,
      name: trimmed,
      parentId: parentId,
    );
    productCategories.add(localCategory);
    productCategories.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    notifyListeners();

    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      await LocalRepository.saveCategories([localCategory], companyId);
      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'CATEGORY',
        action: 'CREATE',
        entityId: catId,
        payload: {
          'name': trimmed,
          if (parentId != null && parentId.isNotEmpty) 'parentId': parentId,
        },
      );
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Category "$trimmed" saved locally.', category: localCategory);
    }

    try {
      final res = await apiClient.postJson('/api/v1/inventory/categories', {
        'name': trimmed,
        if (parentId != null && parentId.isNotEmpty) 'parentId': parentId,
      });
      ProductCategoryModel? created;
      if (res['category'] is Map<String, dynamic>) {
        created = ProductCategoryModel.fromJson(res['category'] as Map<String, dynamic>);
        final idx = productCategories.indexWhere((c) => c.id == catId);
        if (idx >= 0) {
          productCategories[idx] = created;
        } else {
          productCategories.add(created);
        }
        productCategories.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        notifyListeners();
      }
      return (success: true, message: 'Category "$trimmed" created.', category: created ?? localCategory);
    } on ApiException catch (e) {
      productCategories.removeWhere((c) => c.id == catId);
      notifyListeners();
      return (success: false, message: e.message, category: null);
    }
  }

  Future<({bool success, String message})> createProduct(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final prodId = _nextOutboxUuid();
      final catId = body['categoryId']?.toString();
      final matchedCat = productCategories.where((c) => c.id == catId).firstOrNull;
      final initialStock = (body['initialStock'] as num?)?.toInt() ?? 0;
      final cost = (body['purchaseCost'] as num?)?.toDouble() ?? 0.0;
      final price = (body['sellingPrice'] as num?)?.toDouble() ?? 0.0;
      final localProduct = ProductModel(
        id: prodId,
        name: body['name']?.toString() ?? 'Item',
        description: body['description']?.toString(),
        sku: body['sku']?.toString() ?? 'PR-001',
        barcode: body['barcode']?.toString() ?? '',
        category: matchedCat?.name ?? body['categoryName']?.toString() ?? 'General',
        categoryId: catId,
        purchaseCost: cost,
        sellingPrice: price,
        stockQuantity: initialStock,
        reorderThreshold: (body['reorderThreshold'] as num?)?.toInt() ?? 5,
        unit: body['unit']?.toString() ?? 'pcs',
        taxRate: (body['taxRate'] as num?)?.toDouble() ?? 10.0,
      );

      products.add(localProduct);
      products.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      await LocalRepository.saveProducts([localProduct], companyId);

      if (initialStock > 0 && cost > 0) {
        final stockTotal = _roundBhd(initialStock * cost);
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Initial Inventory ${localProduct.sku} (${localProduct.name})',
          sourceTransaction: 'STOCK_LOG',
          lines: [
            (accountCode: '1300', debit: stockTotal, credit: 0.0, lineDesc: 'Inventory asset ${localProduct.sku}'),
            (accountCode: '1010', debit: 0.0, credit: stockTotal, lineDesc: 'Cash/Capital outlay ${localProduct.sku}'),
          ],
        );
      }

      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'PRODUCT',
        action: 'CREATE',
        entityId: prodId,
        payload: {
          ...body,
          if ((body['categoryName'] == null || body['categoryName'].toString().isEmpty) && matchedCat != null)
            'categoryName': matchedCat.name,
        },
      );
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Product ${localProduct.name} saved locally.');
    }

    try {
      final res = await apiClient.postJson('/api/v1/products', body);
      if (res['product'] is Map<String, dynamic>) {
        _upsertProductLocally(res['product'] as Map<String, dynamic>);
      }
      if (res['movement'] is Map<String, dynamic>) {
        _upsertMovementLocally(res['movement'] as Map<String, dynamic>);
      }
      notifyListeners();
      unawaited(Future.wait([loadProductsAndInventory(), loadAccounting()]));
      return (success: true, message: 'Product added.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<List<ProductModel>> fetchArchivedProducts() async {
    try {
      final res = await apiClient.getJson('/api/v1/products?archivedOnly=true');
      final raw = res['products'];
      if (raw is List) {
        return raw.whereType<Map<String, dynamic>>().map(ProductModel.fromJson).toList();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  Future<({bool success, String message})> updateProduct(String id, Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    try {
      final res = await apiClient.patchJson('/api/v1/products/$id', body);
      if (res['product'] is Map<String, dynamic>) {
        final rawProd = res['product'] as Map<String, dynamic>;
        final isArchived = body['isActive'] == false || rawProd['isActive'] == false;
        if (isArchived) {
          products.removeWhere((p) => p.id == id);
          if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
            unawaited(LocalRepository.deleteProduct(id, companyId));
          }
        } else {
          _upsertProductLocally(rawProd);
          if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
            final updated = products.where((p) => p.id == id).toList();
            if (updated.isNotEmpty) unawaited(LocalRepository.saveProducts(updated, companyId));
          }
        }
      }
      notifyListeners();
      return (success: true, message: 'Product updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> logUnifiedStockMovement(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';

    // When online, execute against Fastify + PostgreSQL directly so server UUIDs,
    // AVCO, supplier records, and GL journal numbers return immediately.
    if (syncEngine.isOnline) {
      try {
        final res = await apiClient.postJson('/api/v1/inventory/stock-log', body);
        if (res['product'] is Map<String, dynamic>) {
          _upsertProductLocally(res['product'] as Map<String, dynamic>);
        }
        if (res['movement'] is Map<String, dynamic>) {
          _upsertMovementLocally(res['movement'] as Map<String, dynamic>);
          final movId = (res['movement'] as Map<String, dynamic>)['id']?.toString();
          final fileData = body['receiptFileData']?.toString();
          if (movId != null && fileData != null && fileData.isNotEmpty && companyId.isNotEmpty) {
            unawaited(LocalRepository.saveCachedReceipt(
              movementId: movId,
              companyId: companyId,
              fileName: body['receiptFileName']?.toString(),
              fileData: fileData,
            ));
          }
        }
        if (res['purchaseBill'] is Map<String, dynamic>) {
          final bill = PurchaseBillModel.fromJson(res['purchaseBill'] as Map<String, dynamic>);
          purchaseBills.removeWhere((b) => b.id == bill.id);
          purchaseBills.insert(0, bill);
          if (companyId.isNotEmpty) {
            unawaited(LocalRepository.savePurchases([bill], companyId));
          }
        }
        notifyListeners();
        unawaited(Future.wait([loadProductsAndInventory(), loadPurchases(), loadAccounting()]));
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
        if (e.code != 'NETWORK_ERROR' && e.statusCode != 0) {
          return (success: false, message: e.message);
        }
        // Network error — fall through to local-first SQLite + Outbox path below.
      } catch (_) {
        // Network error — fall through to local-first SQLite + Outbox path below.
      }
    }

    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final isNewProd = (body['mode'] ?? '').toString().toUpperCase() == 'NEW_PRODUCT';
      String prodId = body['productId']?.toString() ?? '';
      final qty = isNewProd
          ? ((body['initialStock'] as num?)?.toInt() ?? 0)
          : ((body['quantity'] as num?)?.toInt() ?? 0);
      final movType = isNewProd
          ? 'PURCHASE'
          : (body['movementType'] ?? 'ADJUSTMENT').toString().toUpperCase();
      final costPerUnit = isNewProd
          ? ((body['purchaseCost'] as num?)?.toDouble() ?? 0.0)
          : ((body['unitCost'] as num?)?.toDouble() ?? (body['costPerUnit'] as num?)?.toDouble() ?? 0.0);
      final discountAmt = (body['discountAmount'] as num?)?.toDouble() ?? 0.0;

      ProductModel? prod;
      if (isNewProd) {
        prodId = _nextOutboxUuid();
        final catId = body['categoryId']?.toString();
        final catName = catId == null
            ? 'Uncategorized'
            : (productCategories.where((c) => c.id == catId).firstOrNull?.name ?? 'Uncategorized');
        prod = ProductModel(
          id: prodId,
          name: body['name']?.toString() ?? 'New Product',
          description: body['description']?.toString(),
          sku: body['sku']?.toString() ?? '',
          barcode: body['sku']?.toString() ?? '',
          category: catName,
          categoryId: catId,
          purchaseCost: costPerUnit,
          sellingPrice: (body['sellingPrice'] as num?)?.toDouble() ?? 0.0,
          stockQuantity: qty,
          reorderThreshold: (body['reorderThreshold'] as num?)?.toInt() ?? 5,
          unit: body['unit']?.toString() ?? 'pcs',
          remindAt: body['remindAt'] != null ? DateTime.tryParse(body['remindAt'].toString()) : null,
        );
        products.insert(0, prod);
        unawaited(LocalRepository.saveProducts([prod], companyId));
      } else {
        final pIdx = products.indexWhere((p) => p.id == prodId);
        prod = pIdx >= 0 ? products[pIdx] : null;
        if (prod != null) {
          final signedDelta = (movType == 'SALE' || movType == 'DAMAGE' || movType == 'OUT') ? -qty : qty;
          prod.stockQuantity = (prod.stockQuantity + signedDelta).clamp(0, 9999999);
          unawaited(LocalRepository.saveProducts([prod], companyId));
        }
      }

      final netCost = _roundBhd(((qty * costPerUnit) - discountAmt).clamp(0.0, 9999999.0));
      final mov = StockMovementModel(
        id: _nextOutboxUuid(),
        productId: prodId,
        productSku: prod?.sku ?? '',
        date: DateTime.now(),
        type: movType,
        productName: prod?.name ?? 'Product',
        quantity: qty,
        costPerUnit: costPerUnit,
        totalCost: netCost,
        paymentMethod: body['paymentMethod']?.toString() ?? 'CASH',
        cashAmount: (body['cashAmount'] as num?)?.toDouble() ?? 0.0,
        bankAmount: (body['bankAmount'] as num?)?.toDouble() ?? 0.0,
        reference: 'STK-LOC-${DateTime.now().millisecondsSinceEpoch % 100000}',
        recordedBy: authService.currentUser?.fullName ?? 'Staff',
        supplierId: body['supplierId']?.toString(),
        note: body['note']?.toString(),
      );
      stockMovements.insert(0, mov);
      unawaited(LocalRepository.saveStockMovements([mov], companyId));

      if (mov.totalCost > 0 && (movType == 'PURCHASE' || movType == 'PURCHASE_RECEIPT')) {
        final cashAmt = mov.paymentMethod == 'CASH' ? mov.totalCost : (mov.paymentMethod == 'SPLIT' ? mov.cashAmount : 0.0);
        final bankAmt = mov.paymentMethod == 'BANK' ? mov.totalCost : (mov.paymentMethod == 'SPLIT' ? mov.bankAmount : 0.0);
        final creditAmt = _roundBhd((mov.totalCost - cashAmt - bankAmt).clamp(0.0, mov.totalCost));
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Stock Purchase ${mov.productName} x$qty',
          sourceTransaction: 'STOCK_LOG',
          lines: [
            (accountCode: '1300', debit: mov.totalCost, credit: 0.0, lineDesc: 'Inventory ${mov.productName}'),
            if (cashAmt > 0) (accountCode: '1010', debit: 0.0, credit: cashAmt, lineDesc: 'Cash paid'),
            if (bankAmt > 0) (accountCode: '1020', debit: 0.0, credit: bankAmt, lineDesc: 'Bank paid'),
            if (creditAmt > 0) (accountCode: '2010', debit: 0.0, credit: creditAmt, lineDesc: 'AP Vendor'),
          ],
        );
      }

      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'STOCK_MOVEMENT',
        action: 'CREATE',
        entityId: mov.id,
        payload: body,
      );
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: isNewProd ? 'Product created & queued locally.' : 'Stock movement logged locally.');
    }

    return (success: false, message: 'Unable to log stock movement offline without local storage.');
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
    final companyId = authService.currentCompany?.id ?? '';
    try {
      final res = await apiClient.deleteJson('/api/v1/inventory/movements/$movementId');
      if (res['product'] is Map<String, dynamic>) {
        _upsertProductLocally(res['product'] as Map<String, dynamic>);
      }
      stockMovements.removeWhere((m) => m.id == movementId);
      if (companyId.isNotEmpty) {
        unawaited(LocalRepository.deleteStockMovement(movementId, companyId));
      }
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
      if (e.statusCode == 404) {
        // Movement was already deleted on the server; purge stale row from memory and SQLite.
        stockMovements.removeWhere((m) => m.id == movementId);
        if (companyId.isNotEmpty) {
          unawaited(LocalRepository.deleteStockMovement(movementId, companyId));
        }
        notifyListeners();
        return (
          success: false,
          message: 'This stock movement was already deleted or reversed. Removed the stale entry from your view.',
        );
      }
      return (success: false, message: e.message);
    }
  }

  Future<({String? fileName, String? fileData})> getStockMovementReceipt(String movementId) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (companyId.isNotEmpty) {
      final cached = await LocalRepository.loadCachedReceipt(movementId, companyId);
      if (cached != null) {
        return cached;
      }
    }
    final res = await apiClient.getJson('/api/v1/inventory/movements/$movementId/receipt');
    final rec = res['receipt'] is Map ? res['receipt'] as Map<String, dynamic> : const <String, dynamic>{};
    final fileName = rec['receiptFileName']?.toString();
    final fileData = rec['receiptFileData']?.toString();
    if (companyId.isNotEmpty && fileData != null && fileData.isNotEmpty) {
      unawaited(LocalRepository.saveCachedReceipt(
        movementId: movementId,
        companyId: companyId,
        fileName: fileName,
        fileData: fileData,
      ));
    }
    return (fileName: fileName, fileData: fileData);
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
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final supId = _nextOutboxUuid();
      final localSup = SupplierModel(
        id: supId,
        name: body['name']?.toString() ?? 'New Supplier',
        contactPerson: body['contactPerson']?.toString(),
        email: body['email']?.toString(),
        phone: body['phone']?.toString(),
      );
      suppliers.add(localSup);
      suppliers.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      await LocalRepository.saveSuppliers([localSup], companyId);
      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'SUPPLIER',
        action: 'CREATE',
        entityId: supId,
        payload: body,
      );
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Supplier saved locally.');
    }

    try {
      await apiClient.postJson('/api/v1/suppliers', body);
      unawaited(loadProductsAndInventory());
      return (success: true, message: 'Supplier saved.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> createAccount(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final accId = _nextOutboxUuid();
      final code = body['code']?.toString() ?? '';
      final name = body['name']?.toString() ?? '';
      final rawCat = (body['category'] ?? 'EXPENSE').toString();
      final catLabel = rawCat[0].toUpperCase() + rawCat.substring(1).toLowerCase();
      final nbRaw = (body['normalBalance'] ?? 'DEBIT').toString().toUpperCase();
      final openingBal = _roundBhd((body['openingBalance'] as num?)?.toDouble() ?? 0.0);

      final localAcc = AccountModel(
        id: accId,
        code: code,
        name: name,
        category: catLabel,
        normalBalance: nbRaw == 'CREDIT' ? 'Credit' : 'Debit',
        currentBalance: 0.0,
      );
      chartOfAccounts.removeWhere((a) => a.code == localAcc.code);
      chartOfAccounts.add(localAcc);
      chartOfAccounts.sort((a, b) => a.code.compareTo(b.code));
      await LocalRepository.saveAccounts([localAcc], companyId, pruneSeededPlaceholders: false);

      if (openingBal > 0 && code != '3010') {
        final isDeb = nbRaw == 'DEBIT';
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Opening balance for $code $name',
          sourceTransaction: 'OPENING_BALANCE',
          lines: [
            (accountCode: code, debit: isDeb ? openingBal : 0.0, credit: isDeb ? 0.0 : openingBal, lineDesc: 'Opening balance ($name)'),
            (accountCode: '3010', debit: isDeb ? 0.0 : openingBal, credit: isDeb ? openingBal : 0.0, lineDesc: 'Owner Capital offset'),
          ],
        );
      }

      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'ACCOUNT',
        action: 'CREATE',
        entityId: accId,
        payload: body,
      );
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Ledger account $code created locally.');
    }

    try {
      await apiClient.postJson('/api/v1/accounting/accounts', body);
      unawaited(Future.wait([loadAccounting(), loadDashboard()]));
      return (success: true, message: 'Ledger account created.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateAccount(
      String id, Map<String, dynamic> body) async {
    try {
      await apiClient.patchJson('/api/v1/accounting/accounts/$id', body);
      unawaited(Future.wait([loadAccounting(), loadDashboard()]));
      return (success: true, message: 'Ledger account updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> deleteAccount(String id) async {
    try {
      await apiClient.deleteJson('/api/v1/accounting/accounts/$id');
      unawaited(Future.wait([loadAccounting(), loadDashboard()]));
      return (success: true, message: 'Ledger account deleted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> postManualJournal(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final rawLines = (body['lines'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
      final parsedDate = body['transactionDate'] != null ? DateTime.tryParse(body['transactionDate'].toString()) : null;
      final posted = await _applyLocalJournalPosting(
        companyId: companyId,
        description: body['description']?.toString() ?? 'Manual Journal Entry',
        sourceTransaction: 'MANUAL_JOURNAL',
        date: parsedDate,
        lines: rawLines
            .map((l) => (
                  accountCode: l['accountCode']?.toString() ?? '',
                  debit: (l['debit'] as num?)?.toDouble() ?? 0.0,
                  credit: (l['credit'] as num?)?.toDouble() ?? 0.0,
                  lineDesc: l['description']?.toString(),
                ))
            .toList(),
      );
      if (posted == null) {
        return (success: false, message: 'Journal entry must contain >= 2 lines and Debit total must equal Credit total.');
      }
      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'JOURNAL_ENTRY',
        action: 'CREATE',
        entityId: posted.id,
        payload: body,
      );
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      if (body['linkOperational'] != null && syncEngine.isOnline) {
        unawaited(syncEngine.syncNow());
      }
      return (success: true, message: 'Journal entry posted locally (${posted.referenceNumber}).');
    }

    try {
      await apiClient.postJson('/api/v1/accounting/journals/manual', body);
      final linkKind = (body['linkOperational'] as Map<String, dynamic>?)?['kind']?.toString();
      unawaited(Future.wait([
        loadAccounting(),
        loadDashboard(),
        if (linkKind == 'EXPENSE') loadExpenses(),
        if (linkKind == 'PURCHASE_BILL') loadPurchases(),
        if (linkKind == 'INVOICE') loadInvoicingAndCustomers(),
      ]));
      return (success: true, message: 'Journal entry posted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> editJournal(
      String id, Map<String, dynamic> body) async {
    try {
      if (syncEngine.status == SyncStatus.syncing || syncEngine.pendingCount > 0) {
        await syncEngine.syncNow();
      }
      final res = await apiClient.patchJson('/api/v1/accounting/journals/$id', body);
      if (res['entry'] is Map<String, dynamic>) {
        final updatedModel = JournalEntryModel.fromJson(res['entry'] as Map<String, dynamic>);
        final idx = journalEntries.indexWhere((e) => e.id == id);
        if (idx >= 0) {
          journalEntries[idx] = updatedModel;
        } else {
          journalEntries.insert(0, updatedModel);
        }
        final compId = authService.currentCompany?.id ?? '';
        if (compId.isNotEmpty) {
          unawaited(LocalRepository.saveJournalEntries([updatedModel], compId));
        }
        notifyListeners();
      }
      unawaited(Future.wait([loadAccounting(), loadDashboard()]));
      return (success: true, message: 'Journal entry updated with audit log.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> reverseJournal(String id, String reason) async {
    try {
      await apiClient.postJson('/api/v1/accounting/journals/$id/reverse', {'reason': reason});
      unawaited(Future.wait([loadAccounting(), loadDashboard()]));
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
    final companyId = authService.currentCompany?.id ?? '';
    final decAmt = _roundBhd(amount);
    if (fromCode == toCode || decAmt <= 0) {
      return (success: false, message: 'Source and destination accounts must differ and amount must be positive.');
    }
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final desc = description?.trim().isNotEmpty == true
          ? description!.trim()
          : 'Internal Liquidity Transfer: $fromCode -> $toCode (${decAmt.toStringAsFixed(3)} BHD)';
      await _applyLocalJournalPosting(
        companyId: companyId,
        description: desc,
        sourceTransaction: 'TRANSFER',
        lines: [
          (accountCode: toCode, debit: decAmt, credit: 0.0, lineDesc: desc),
          (accountCode: fromCode, debit: 0.0, credit: decAmt, lineDesc: desc),
        ],
      );
      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'LIQUIDITY_TRANSFER',
        action: 'CREATE',
        entityId: _nextOutboxUuid(),
        payload: {
          'fromAccountCode': fromCode,
          'toAccountCode': toCode,
          'amount': decAmt,
          if (description != null && description.isNotEmpty) 'description': description,
        },
      );
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Internal transfer posted locally.');
    }

    try {
      await apiClient.postJson('/api/v1/accounting/transfers', {
        'fromAccountCode': fromCode,
        'toAccountCode': toCode,
        'amount': amount,
        if (description != null && description.isNotEmpty) 'description': description,
      });
      unawaited(Future.wait([loadAccounting(), loadDashboard()]));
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

  Future<Map<String, dynamic>?> fetchProfitAndLossReport({
    String? startDate,
    String? endDate,
    String basis = 'ACCRUAL',
    String? compareStartDate,
    String? compareEndDate,
    String accountFilter = 'ALL',
    List<String>? groupIds,
    List<String>? accountIds,
  }) async {
    final query = <String, String>{
      'basis': basis,
      'accountFilter': accountFilter,
      if (startDate != null && startDate.isNotEmpty) 'startDate': startDate,
      if (endDate != null && endDate.isNotEmpty) 'endDate': endDate,
      if (compareStartDate != null && compareStartDate.isNotEmpty)
        'compareStartDate': compareStartDate,
      if (compareEndDate != null && compareEndDate.isNotEmpty)
        'compareEndDate': compareEndDate,
      if (groupIds != null && groupIds.isNotEmpty) 'groupIds': groupIds.join(','),
      if (accountIds != null && accountIds.isNotEmpty) 'accountIds': accountIds.join(','),
    };
    final res = await fetchFinancialReport('profit-and-loss', query: query);
    return res?['report'] as Map<String, dynamic>?;
  }

  Future<Map<String, dynamic>?> fetchTrialBalanceReport({
    String mode = 'AS_OF',
    String? asOfDate,
    String? startDate,
    String? endDate,
    String? compareAsOfDate,
    String accountFilter = 'ALL',
    List<String>? groupIds,
    List<String>? accountIds,
  }) async {
    final query = <String, String>{
      'mode': mode,
      'accountFilter': accountFilter,
      if (asOfDate != null && asOfDate.isNotEmpty) 'asOfDate': asOfDate,
      if (startDate != null && startDate.isNotEmpty) 'startDate': startDate,
      if (endDate != null && endDate.isNotEmpty) 'endDate': endDate,
      if (compareAsOfDate != null && compareAsOfDate.isNotEmpty)
        'compareAsOfDate': compareAsOfDate,
      if (groupIds != null && groupIds.isNotEmpty) 'groupIds': groupIds.join(','),
      if (accountIds != null && accountIds.isNotEmpty) 'accountIds': accountIds.join(','),
    };
    final res = await fetchFinancialReport('trial-balance', query: query);
    return res?['report'] as Map<String, dynamic>?;
  }

  Future<Map<String, dynamic>?> fetchBalanceSheetReport({
    String? asOfDate,
    String? compareAsOfDate,
    String accountFilter = 'ALL',
    List<String>? groupIds,
    List<String>? accountIds,
  }) async {
    final query = <String, String>{
      'accountFilter': accountFilter,
      if (asOfDate != null && asOfDate.isNotEmpty) 'asOfDate': asOfDate,
      if (compareAsOfDate != null && compareAsOfDate.isNotEmpty)
        'compareAsOfDate': compareAsOfDate,
      if (groupIds != null && groupIds.isNotEmpty) 'groupIds': groupIds.join(','),
      if (accountIds != null && accountIds.isNotEmpty) 'accountIds': accountIds.join(','),
    };
    final res = await fetchFinancialReport('balance-sheet', query: query);
    return res?['report'] as Map<String, dynamic>?;
  }

  Future<Map<String, dynamic>?> fetchGeneralLedgerReport({
    required String accountId,
    String? startDate,
    String? endDate,
    int limit = 200,
    int offset = 0,
  }) async {
    final query = <String, String>{
      'accountId': accountId,
      'limit': limit.toString(),
      'offset': offset.toString(),
      if (startDate != null && startDate.isNotEmpty) 'startDate': startDate,
      if (endDate != null && endDate.isNotEmpty) 'endDate': endDate,
    };
    final res = await fetchFinancialReport('general-ledger', query: query);
    return res?['report'] as Map<String, dynamic>?;
  }

  /// Populates cached Financial Statements on the store so Financial Overview switches at 0ms.
  Future<void> refreshFinancialReports({bool refreshLedger = false}) async {
    if (isLoadingReports) return;

    if (chartOfAccounts.isNotEmpty) {
      cachedProfitAndLoss ??= buildLocalProfitAndLoss();
      cachedBalanceSheet ??= buildLocalBalanceSheet();
      cachedTrialBalance ??= buildLocalTrialBalance();
    }

    isLoadingReports = true;
    notifyListeners();
    try {
      if (refreshLedger) {
        unawaited(Future.wait([loadAccounting(), loadDashboard()]));
      }
      final results = await Future.wait([
        fetchFinancialReport('profit-and-loss'),
        fetchFinancialReport('balance-sheet'),
        fetchFinancialReport('trial-balance'),
      ]);
      cachedProfitAndLoss = results[0]?['report'] as Map<String, dynamic>? ??
          (chartOfAccounts.isNotEmpty ? buildLocalProfitAndLoss() : cachedProfitAndLoss);
      cachedBalanceSheet = results[1]?['report'] as Map<String, dynamic>? ??
          (chartOfAccounts.isNotEmpty ? buildLocalBalanceSheet() : cachedBalanceSheet);
      cachedTrialBalance = results[2]?['report'] as Map<String, dynamic>? ??
          (chartOfAccounts.isNotEmpty ? buildLocalTrialBalance() : cachedTrialBalance);
    } finally {
      isLoadingReports = false;
      notifyListeners();
    }
  }

  Future<({bool success, String message})> createCustomer(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    final custId = _nextOutboxUuid();
    final name = (body['name'] as String?)?.trim() ?? 'New Customer';
    final category = (body['category'] as String?) ?? 'CUSTOMER';
    final optimistic = CustomerModel(
      id: custId,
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

    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      await LocalRepository.saveCustomers([optimistic], companyId);
      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'CUSTOMER',
        action: 'CREATE',
        entityId: custId,
        payload: body,
      );
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Customer saved locally.');
    }

    try {
      await apiClient.postJson('/api/v1/customers', body);
      unawaited(Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]));
      return (success: true, message: 'Customer created.');
    } on ApiException catch (e) {
      customers.removeWhere((c) => c.id == custId);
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
        final invId = _nextOutboxUuid();
        final outboxId = _nextOutboxUuid();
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

        final custId = body['customerId']?.toString();
        final resolvedCustomerName = body['inlineCustomer']?['name']?.toString() ??
            (custId != null && custId.isNotEmpty
                ? (customers.where((c) => c.id == custId).firstOrNull?.name ?? 'Customer')
                : 'Walk-in Customer');
        final hasDueDate = body['dueDate'] != null && body['dueDate'].toString().trim().isNotEmpty;
        final paymentTerms = body['paymentTerms']?.toString() ?? (hasDueDate ? 'Due on Receipt' : 'NO_DUE_DATE');

        final localInv = InvoiceModel(
          id: invId,
          invoiceNumber: invNumber,
          invoiceType: 'SALES',
          customerId: (custId != null && custId.isNotEmpty) ? custId : null,
          customerName: resolvedCustomerName,
          issueDate: DateTime.now(),
          dueDate: hasDueDate ? (DateTime.tryParse(body['dueDate'].toString()) ?? DateTime.now()) : DateTime.now(),
          subtotal: subtotal,
          taxAmount: taxTotal,
          totalAmount: total,
          paidAmount: 0.0,
          status: 'Issued',
          notes: body['notes']?.toString() ?? '',
          orderNumber: body['orderNumber']?.toString(),
          subject: body['subject']?.toString(),
          paymentTerms: paymentTerms,
          templateFamily: body['templateFamily']?.toString() ?? 'APEX_MODERN',
          isTaxInclusive: body['isTaxInclusive'] == true,
          customerNotes: body['customerNotes']?.toString(),
          termsAndConditions: body['termsAndConditions']?.toString(),
          lines: lines.map((l) {
            final q = (l['quantity'] as num?)?.toDouble() ?? 1.0;
            final p = (l['unitPrice'] as num?)?.toDouble() ?? 0.0;
            final r = (l['taxRate'] as num?)?.toDouble() ?? 0.10;
            return InvoiceLineModel(
              productId: l['productId']?.toString(),
              description: l['description']?.toString() ?? '',
              specifications: l['specifications']?.toString(),
              quantity: q,
              unitPrice: p,
              vatTreatment: r > 0.001 ? 'standard' : 'zero',
            );
          }).toList(),
        );

        await LocalRepository.saveInvoice(localInv, companyId);
        await OutboxRepository.enqueue(
          id: outboxId,
          companyId: companyId,
          entityType: 'INVOICE',
          action: 'CREATE',
          entityId: invId,
          payload: body,
        );

        invoices.insert(0, localInv);
        final roundSub = _roundBhd(subtotal);
        final roundTax = _roundBhd(taxTotal);
        final roundTot = _roundBhd(roundSub + roundTax);
        if (roundTot > 0) {
          await _applyLocalJournalPosting(
            companyId: companyId,
            description: 'Tax Invoice $invNumber',
            sourceTransaction: 'INVOICE',
            lines: [
              (accountCode: '1200', debit: roundTot, credit: 0.0, lineDesc: 'AR $invNumber'),
              (accountCode: '4010', debit: 0.0, credit: roundSub, lineDesc: 'Sales $invNumber'),
              if (roundTax > 0) (accountCode: '2100', debit: 0.0, credit: roundTax, lineDesc: 'VAT Output $invNumber'),
            ],
          );
        }
        dataRefreshNotifier.notify(RefreshDomain.invoices);
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        dataRefreshNotifier.notify(RefreshDomain.customers);
        notifyListeners();

        unawaited(syncEngine.refreshPendingCount());
        unawaited(syncEngine.syncNow());

        return (
          success: true,
          message: 'Invoice $invNumber saved locally. Queued for background sync.',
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
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = invoices.indexWhere((i) => i.id == invoiceId);
      if (idx >= 0) {
        final inv = invoices[idx];
        final prevPaid = inv.paidAmount;
        final newPaid = amountPaid != null
            ? _roundBhd(amountPaid)
            : (status.toUpperCase() == 'PAID' ? inv.totalAmount : prevPaid);
        final deltaPaid = _roundBhd((newPaid - prevPaid).clamp(0.0, inv.totalAmount));
        final updatedInv = InvoiceModel(
          id: inv.id,
          invoiceNumber: inv.invoiceNumber,
          invoiceType: inv.invoiceType,
          categoryLabel: inv.categoryLabel,
          customerId: inv.customerId,
          customerName: inv.customerName,
          issueDate: inv.issueDate,
          dueDate: inv.dueDate,
          subtotal: inv.subtotal,
          taxAmount: inv.taxAmount,
          totalAmount: inv.totalAmount,
          paidAmount: newPaid,
          creditedAmount: inv.creditedAmount,
          status: InvoiceModel.normalizeDisplayStatus(status),
          notes: inv.notes,
          orderNumber: inv.orderNumber,
          subject: inv.subject,
          paymentTerms: inv.paymentTerms,
          templateFamily: inv.templateFamily,
          isTaxInclusive: inv.isTaxInclusive,
          customerNotes: inv.customerNotes,
          termsAndConditions: inv.termsAndConditions,
          isReadOnlyEntry: inv.isReadOnlyEntry,
          lines: inv.lines,
        );
        invoices[idx] = updatedInv;
        await LocalRepository.saveInvoice(updatedInv, companyId);
        if (deltaPaid > 0) {
          final cash = paymentMethod == 'CASH' ? deltaPaid : (cashAmount ?? 0.0);
          final bank = _roundBhd((deltaPaid - cash).clamp(0.0, deltaPaid));
          await _applyLocalJournalPosting(
            companyId: companyId,
            description: 'Payment collected on ${inv.invoiceNumber}',
            sourceTransaction: 'INVOICE_PAYMENT',
            lines: [
              if (cash > 0) (accountCode: '1010', debit: cash, credit: 0.0, lineDesc: 'Cash ${inv.invoiceNumber}'),
              if (bank > 0) (accountCode: '1020', debit: bank, credit: 0.0, lineDesc: 'Bank ${inv.invoiceNumber}'),
              (accountCode: '1200', debit: 0.0, credit: deltaPaid, lineDesc: 'AR settlement ${inv.invoiceNumber}'),
            ],
          );
        }
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'INVOICE_STATUS',
          action: 'UPDATE',
          entityId: invoiceId,
          payload: {
            'status': status,
            if (amountPaid != null) 'amountPaid': amountPaid,
            'paymentMethod': paymentMethod,
            if (cashAmount != null) 'cashAmount': cashAmount,
            if (bankAmount != null) 'bankAmount': bankAmount,
          },
        );
        dataRefreshNotifier.notify(RefreshDomain.invoices);
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        dataRefreshNotifier.notify(RefreshDomain.customers);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        unawaited(syncEngine.syncNow());
        return (success: true, message: 'Invoice status & ledger updated locally.');
      }
    }

    try {
      await apiClient.patchJson('/api/v1/invoices/$invoiceId/status', {
        'status': status,
        'amountPaid': ?amountPaid,
        'paymentMethod': paymentMethod,
        'cashAmount': ?cashAmount,
        'bankAmount': ?bankAmount,
      });
      unawaited(Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]));
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Invoice status & ledger accounts updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> cancelInvoice(String invoiceId, {String? reason}) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = invoices.indexWhere((i) => i.id == invoiceId);
      if (idx >= 0) {
        final inv = invoices[idx];
        final updatedInv = InvoiceModel(
          id: inv.id,
          invoiceNumber: inv.invoiceNumber,
          invoiceType: inv.invoiceType,
          categoryLabel: inv.categoryLabel,
          customerId: inv.customerId,
          customerName: inv.customerName,
          issueDate: inv.issueDate,
          dueDate: inv.dueDate,
          subtotal: inv.subtotal,
          taxAmount: inv.taxAmount,
          totalAmount: inv.totalAmount,
          paidAmount: 0.0,
          creditedAmount: inv.creditedAmount,
          status: 'Cancelled',
          notes: inv.notes,
          orderNumber: inv.orderNumber,
          subject: inv.subject,
          paymentTerms: inv.paymentTerms,
          templateFamily: inv.templateFamily,
          isTaxInclusive: inv.isTaxInclusive,
          customerNotes: inv.customerNotes,
          termsAndConditions: inv.termsAndConditions,
          isReadOnlyEntry: inv.isReadOnlyEntry,
          lines: inv.lines,
        );
        invoices[idx] = updatedInv;
        await LocalRepository.saveInvoice(updatedInv, companyId);
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Cancelled Invoice ${inv.invoiceNumber}${reason != null && reason.isNotEmpty ? " ($reason)" : ""}',
          sourceTransaction: 'INVOICE_CANCEL',
          lines: [
            if (inv.subtotal > 0) (accountCode: '4010', debit: inv.subtotal, credit: 0.0, lineDesc: 'Reverse sales ${inv.invoiceNumber}'),
            if (inv.taxAmount > 0) (accountCode: '2100', debit: inv.taxAmount, credit: 0.0, lineDesc: 'Reverse VAT ${inv.invoiceNumber}'),
            if (inv.totalAmount > 0) (accountCode: '1200', debit: 0.0, credit: inv.totalAmount, lineDesc: 'Reverse AR ${inv.invoiceNumber}'),
          ],
        );
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'INVOICE_CANCEL',
          action: 'UPDATE',
          entityId: invoiceId,
          payload: {
            if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
          },
        );
        dataRefreshNotifier.notify(RefreshDomain.invoices);
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        dataRefreshNotifier.notify(RefreshDomain.customers);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        unawaited(syncEngine.syncNow());
        return (success: true, message: 'Invoice cancelled locally. Syncing reversal.');
      }
    }

    try {
      await apiClient.postJson('/api/v1/invoices/$invoiceId/cancel', {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      dataRefreshNotifier.notify(RefreshDomain.customers);
      return (success: true, message: 'Invoice cancelled. Reversing journals posted & stock returned.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  /// Reverts a Paid / Partially Paid invoice back to Unpaid (`ISSUED`) by reversing
  /// its recorded payment journals cleanly on Postgres and reloading all linked views.
  Future<({bool success, String message})> revertInvoiceToUnpaid(
    String invoiceId, {
    String? reason,
  }) async {
    try {
      if (syncEngine.status == SyncStatus.syncing || syncEngine.pendingCount > 0) {
        await syncEngine.syncNow();
      }
      if (LocalDatabase.isInitialized && await OutboxRepository.getPendingCount() > 0) {
        await syncEngine.syncNow();
      }
      await apiClient.postJson('/api/v1/invoices/$invoiceId/revert-payment', {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      dataRefreshNotifier.notify(RefreshDomain.customers);
      return (success: true, message: 'Invoice payment reversed and status reverted to Unpaid.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateInvoice(String invoiceId, Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    try {
      if (syncEngine.status == SyncStatus.syncing || syncEngine.pendingCount > 0) {
        await syncEngine.syncNow();
      }
      if (LocalDatabase.isInitialized && await OutboxRepository.getPendingCount() > 0) {
        await syncEngine.syncNow();
      }
      final res = await apiClient.putJson('/api/v1/invoices/$invoiceId', body);

      // Update in-memory list and SQLite immediately from the PUT response so
      // the UI reflects edits right away instead of blocking on 4 full reloads.
      if (res['invoice'] is Map<String, dynamic>) {
        final rawInv = Map<String, dynamic>.from(res['invoice'] as Map<String, dynamic>);
        rawInv.putIfAbsent('invoiceType', () => 'SALES');
        final updatedModel = InvoiceModel.fromJson(rawInv);
        final idx = invoices.indexWhere((i) => i.id == invoiceId);
        if (idx >= 0) {
          invoices[idx] = updatedModel;
        } else {
          invoices.insert(0, updatedModel);
        }
        if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
          unawaited(LocalRepository.saveInvoices([updatedModel], companyId));
        }
      }

      notifyListeners();
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      dataRefreshNotifier.notify(RefreshDomain.customers);
      dataRefreshNotifier.notify(RefreshDomain.inventory);

      unawaited(
        Future.wait([
          loadInvoicingAndCustomers(),
          loadAccounting(),
          loadDashboard(),
          loadProductsAndInventory(),
        ]),
      );
      return (success: true, message: 'Invoice updated and ledger balanced.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  /// Computes Customer 360 Statement of Accounts locally from cached SQLite invoices,
  /// credit notes, and receipt vouchers (matches server calculation offline).
  Map<String, dynamic> buildLocalCustomerStatement(
    String customerId, {
    String? startDate,
    String? endDate,
  }) {
    final cust = customers.where((c) => c.id == customerId).firstOrNull;
    final start = startDate != null && startDate.isNotEmpty
        ? DateTime.tryParse(startDate)?.toLocal() ?? DateTime(2000, 1, 1)
        : DateTime(2000, 1, 1);
    final rawEnd = endDate != null && endDate.isNotEmpty
        ? DateTime.tryParse(endDate)?.toLocal() ?? DateTime.now()
        : DateTime.now();
    final end = DateTime(rawEnd.year, rawEnd.month, rawEnd.day, 23, 59, 59);

    final custInvs = invoices.where((i) => i.customerId == customerId).toList();
    final custCns = creditNotes.where((c) => c.customerId == customerId).toList();
    final custRvs = receiptVouchers.where((r) => r.customerId == customerId && !r.isVoid).toList();

    double openingBalance = 0.0;
    for (final inv in custInvs) {
      if (inv.status.toUpperCase() != 'CANCELLED' && inv.issueDate.isBefore(start)) {
        openingBalance = _roundBhd(openingBalance + (inv.totalAmount - inv.paidAmount));
      }
    }
    for (final cn in custCns) {
      if (cn.status.toUpperCase() != 'VOID' && cn.issueDate.isBefore(start)) {
        openingBalance = _roundBhd(openingBalance - cn.totalAmount);
      }
    }

    final events = <Map<String, dynamic>>[];
    for (final inv in custInvs) {
      if (inv.issueDate.isBefore(start) || inv.issueDate.isAfter(end)) continue;
      final isCancelled = inv.status.toUpperCase() == 'CANCELLED';
      events.add({
        '_ts': inv.issueDate.millisecondsSinceEpoch,
        'date': inv.issueDate.toIso8601String(),
        'type': isCancelled ? 'INVOICE_CANCELLED' : 'INVOICE',
        'reference': inv.invoiceNumber,
        'description': isCancelled ? 'Invoice ${inv.invoiceNumber} (Cancelled)' : 'Tax Invoice ${inv.invoiceNumber}',
        'debit': isCancelled ? 0.0 : _roundBhd(inv.totalAmount),
        'credit': 0.0,
        '_delta': isCancelled ? 0.0 : _roundBhd(inv.totalAmount),
        'status': inv.status,
      });
      if (!isCancelled && inv.paidAmount > 0 && custRvs.isEmpty) {
        events.add({
          '_ts': inv.issueDate.millisecondsSinceEpoch + 1,
          'date': inv.issueDate.toIso8601String(),
          'type': 'PAYMENT',
          'reference': 'PMT-${inv.invoiceNumber}',
          'description': 'Payment for ${inv.invoiceNumber}',
          'debit': 0.0,
          'credit': _roundBhd(inv.paidAmount),
          '_delta': -_roundBhd(inv.paidAmount),
          'status': 'POSTED',
        });
      }
    }
    for (final rv in custRvs) {
      if (rv.issueDate.isBefore(start) || rv.issueDate.isAfter(end)) continue;
      events.add({
        '_ts': rv.issueDate.millisecondsSinceEpoch,
        'date': rv.issueDate.toIso8601String(),
        'type': 'RECEIPT_VOUCHER',
        'reference': rv.voucherNumber,
        'description': 'Receipt Voucher ${rv.voucherNumber}',
        'debit': 0.0,
        'credit': _roundBhd(rv.amount),
        '_delta': -_roundBhd(rv.amount),
        'status': rv.status,
      });
    }
    for (final cn in custCns) {
      if (cn.status.toUpperCase() == 'VOID' || cn.issueDate.isBefore(start) || cn.issueDate.isAfter(end)) continue;
      events.add({
        '_ts': cn.issueDate.millisecondsSinceEpoch,
        'date': cn.issueDate.toIso8601String(),
        'type': 'CREDIT_NOTE',
        'reference': cn.creditNoteNumber,
        'description': 'Credit Note ${cn.creditNoteNumber}',
        'debit': 0.0,
        'credit': _roundBhd(cn.totalAmount),
        '_delta': -_roundBhd(cn.totalAmount),
        'status': cn.status,
      });
    }

    events.sort((a, b) => (a['_ts'] as int).compareTo(b['_ts'] as int));
    double running = openingBalance;
    double totalInvoiced = 0.0;
    double totalPaid = 0.0;
    final txs = <Map<String, dynamic>>[];
    for (final ev in events) {
      final d = ev['debit'] as double;
      final c = ev['credit'] as double;
      totalInvoiced = _roundBhd(totalInvoiced + d);
      totalPaid = _roundBhd(totalPaid + c);
      running = _roundBhd(running + (ev['_delta'] as double));
      txs.add({
        'date': ev['date'],
        'type': ev['type'],
        'reference': ev['reference'],
        'description': ev['description'],
        'debit': d,
        'credit': c,
        'runningBalance': running,
        'status': ev['status'],
      });
    }

    return {
      'customer': {
        'id': cust?.id ?? customerId,
        'name': cust?.name ?? 'Customer',
        'crNumber': cust?.crNumber ?? '',
        'vatNumber': cust?.vatNumber ?? '',
        'phone': cust?.phone ?? '',
        'email': cust?.email ?? '',
      },
      'openingBalance': openingBalance,
      'totalInvoiced': totalInvoiced,
      'totalPaid': totalPaid,
      'closingBalance': running,
      'transactions': txs,
      'isOffline': true,
    };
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
      debugPrint('Statement offline fallback used: $e');
      return buildLocalCustomerStatement(customerId, startDate: startDate, endDate: endDate);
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
    } catch (e) {
      debugPrint('Filtered journals offline fallback: $e');
    }
    final q = (search ?? '').trim().toLowerCase();
    final start = startDate != null && startDate.isNotEmpty ? DateTime.tryParse(startDate) : null;
    final endRaw = endDate != null && endDate.isNotEmpty ? DateTime.tryParse(endDate) : null;
    final end = endRaw != null ? DateTime(endRaw.year, endRaw.month, endRaw.day, 23, 59, 59) : null;
    return journalEntries.where((je) {
      if (status != null && status.isNotEmpty && je.status.toUpperCase() != status.toUpperCase()) return false;
      if (start != null && je.date.isBefore(start)) return false;
      if (end != null && je.date.isAfter(end)) return false;
      if (q.isNotEmpty) {
        return je.referenceNumber.toLowerCase().contains(q) ||
            je.description.toLowerCase().contains(q) ||
            je.sourceTransaction.toLowerCase().contains(q);
      }
      return true;
    }).toList();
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
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final billId = _nextOutboxUuid();
      final supId = body['supplierId']?.toString();
      final newSup = body['newSupplier'] is Map ? body['newSupplier'] as Map<String, dynamic> : null;
      final matchedSup = suppliers.where((s) => s.id == supId).firstOrNull;
      final resolvedVendorName = newSup?['name']?.toString() ??
          matchedSup?.name ??
          body['supplierName']?.toString() ??
          'Supplier';
      final fundingRaw = (body['fundingSource'] ?? body['paymentSource'] ?? body['paymentMethod'] ?? 'CREDIT').toString().toUpperCase();
      final isCredit = fundingRaw == 'CREDIT';
      final isReimbursable = fundingRaw == 'EMPLOYEE_REIMBURSABLE' || fundingRaw == 'SHAREHOLDER_LOAN';
      final fundedByUserId = body['fundedByUserId']?.toString();
      final fundedByLabel = body['fundedByLabel']?.toString();
      final rawItems = (body['items'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
      double subtotal = 0.0;
      double taxTotal = 0.0;
      final parsedItems = <PurchaseBillItemModel>[];
      for (final item in rawItems) {
        final q = (item['quantity'] as num?)?.toDouble() ?? 1.0;
        final c = (item['unitCost'] ?? item['unitPrice'] as num?)?.toDouble() ?? 0.0;
        final rate = (item['taxRate'] as num?)?.toDouble() ?? 0.10;
        final normRate = rate > 1.0 ? rate / 100.0 : rate;
        final net = _roundBhd(q * c);
        subtotal = _roundBhd(subtotal + net);
        taxTotal = _roundBhd(taxTotal + _roundBhd(net * normRate));
        parsedItems.add(PurchaseBillItemModel(
          productId: item['productId']?.toString(),
          description: item['description']?.toString() ?? 'Item',
          specifications: item['specifications']?.toString(),
          quantity: q,
          unitCost: c,
          taxRate: normRate,
        ));
      }
      final total = _roundBhd(subtotal + taxTotal);
      final billNum = 'BILL-LOC-${DateTime.now().millisecondsSinceEpoch % 100000}';
      final localBill = PurchaseBillModel(
        id: billId,
        billNumber: billNum,
        supplierId: supId,
        partyId: body['partyId']?.toString(),
        vendorName: resolvedVendorName,
        vendorCompany: resolvedVendorName,
        vendorPhone: newSup?['phone']?.toString() ?? matchedSup?.phone ?? '—',
        vendorEmail: newSup?['email']?.toString() ?? matchedSup?.email ?? '—',
        billDate: body['billDate'] != null ? DateTime.tryParse(body['billDate'].toString()) ?? DateTime.now() : DateTime.now(),
        dueDate: body['dueDate'] != null ? DateTime.tryParse(body['dueDate'].toString()) ?? DateTime.now() : DateTime.now(),
        subtotal: subtotal,
        taxAmount: taxTotal,
        totalAmount: total,
        paidAmount: isCredit ? 0.0 : total,
        status: isCredit ? 'Pending' : 'Paid',
        paymentSource: isCredit ? 'CREDIT' : (fundingRaw == 'CASH' ? 'CASH' : 'BANK'),
        fundingSource: fundingRaw,
        fundedByUserId: fundedByUserId,
        fundedByLabel: fundedByLabel,
        reimbursementStatus: isReimbursable ? 'PENDING' : null,
        category: body['category']?.toString() ?? 'Inventory',
        items: parsedItems,
        notes: body['notes']?.toString() ?? '',
      );

      purchaseBills.insert(0, localBill);
      await LocalRepository.savePurchases([localBill], companyId);
      final billCreditCode = _resolveExpenseCreditAccountCode(fundingRaw, hasSupplier: true);
      if (total > 0) {
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Purchase Bill $billNum (${localBill.vendorCompany})',
          sourceTransaction: 'PURCHASE_BILL',
          date: localBill.billDate,
          lines: [
            (accountCode: '1300', debit: subtotal, credit: 0.0, lineDesc: 'Inventory/Purchase $billNum'),
            if (taxTotal > 0) (accountCode: '2110', debit: taxTotal, credit: 0.0, lineDesc: 'VAT Input $billNum'),
            (
              accountCode: billCreditCode,
              debit: 0.0,
              credit: total,
              lineDesc: isReimbursable
                  ? 'Funded by ${fundedByLabel ?? "Staff/Shareholder"} ($billNum)'
                  : '$fundingRaw ${localBill.vendorCompany}',
            ),
          ],
        );
      }

      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'PURCHASE_BILL',
        action: 'CREATE',
        entityId: billId,
        payload: body,
      );
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Purchase bill $billNum saved locally.');
    }

    try {
      await apiClient.postJson('/api/v1/purchases', body);
      unawaited(Future.wait([
        loadPurchases(),
        loadInvoicingAndCustomers(),
        loadProductsAndInventory(),
        loadAccounting(),
        loadDashboard(),
      ]));
      return (success: true, message: 'Purchase bill recorded.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> payPurchaseBill(String billId, Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = purchaseBills.indexWhere((b) => b.id == billId);
      if (idx >= 0) {
        final b = purchaseBills[idx];
        final payAmt = _roundBhd((body['amount'] as num?)?.toDouble() ?? b.balanceDue);
        final newPaid = _roundBhd(b.paidAmount + payAmt);
        final nextStatus = newPaid >= _roundBhd(b.totalAmount - b.creditedAmount) ? 'Paid' : 'Partially Paid';
        final payMethod = (body['paymentSource'] ?? body['paymentMethod'] ?? 'BANK').toString().toUpperCase();
        final isReimb = payMethod == 'EMPLOYEE_REIMBURSABLE' || payMethod == 'SHAREHOLDER_LOAN';
        final updatedBill = PurchaseBillModel(
          id: b.id,
          billNumber: b.billNumber,
          supplierId: b.supplierId,
          partyId: b.partyId,
          vendorName: b.vendorName,
          vendorCompany: b.vendorCompany,
          vendorPhone: b.vendorPhone,
          vendorEmail: b.vendorEmail,
          billDate: b.billDate,
          dueDate: b.dueDate,
          subtotal: b.subtotal,
          taxAmount: b.taxAmount,
          totalAmount: b.totalAmount,
          paidAmount: newPaid,
          creditedAmount: b.creditedAmount,
          status: nextStatus,
          paymentSource: payMethod,
          fundingSource: payMethod,
          fundedByUserId: body['fundedByUserId']?.toString() ?? b.fundedByUserId,
          fundedByLabel: body['fundedByLabel']?.toString() ?? b.fundedByLabel,
          reimbursementStatus: isReimb ? 'PENDING' : b.reimbursementStatus,
          reimbursedAmount: b.reimbursedAmount,
          category: b.category,
          items: b.items,
          notes: b.notes,
        );
        purchaseBills[idx] = updatedBill;
        await LocalRepository.savePurchases([updatedBill], companyId);
        final cash = payMethod == 'CASH' ? payAmt : ((body['cashAmount'] as num?)?.toDouble() ?? 0.0);
        final bank = _roundBhd((payAmt - cash).clamp(0.0, payAmt));
        final nonSplitCreditCode = _resolveExpenseCreditAccountCode(payMethod, hasSupplier: true);
        if (payAmt > 0) {
          await _applyLocalJournalPosting(
            companyId: companyId,
            description: 'Bill payment ${b.billNumber} (${b.vendorCompany})',
            sourceTransaction: 'BILL_PAYMENT',
            lines: [
              (accountCode: '2010', debit: payAmt, credit: 0.0, lineDesc: 'Clear AP ${b.billNumber}'),
              if (payMethod == 'SPLIT' || payMethod == 'CASH' || payMethod == 'BANK' || payMethod == 'BANK_TRANSFER') ...[
                if (cash > 0) (accountCode: '1010', debit: 0.0, credit: cash, lineDesc: 'Cash ${b.billNumber}'),
                if (bank > 0) (accountCode: '1020', debit: 0.0, credit: bank, lineDesc: 'Bank ${b.billNumber}'),
              ] else
                (accountCode: nonSplitCreditCode, debit: 0.0, credit: payAmt, lineDesc: 'Funded via $payMethod ${b.billNumber}'),
            ],
          );
        }
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'PURCHASE_PAY',
          action: 'UPDATE',
          entityId: billId,
          payload: body,
        );
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Supplier payment posted locally.');
      }
    }

    try {
      await apiClient.postJson('/api/v1/purchases/$billId/pay', body);
      unawaited(Future.wait([
        loadPurchases(),
        loadInvoicingAndCustomers(),
        loadAccounting(),
        loadDashboard(),
      ]));
      return (success: true, message: 'Supplier payment posted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updatePurchaseBill(
    String billId,
    Map<String, dynamic> body,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    try {
      final res = await apiClient.patchJson('/api/v1/purchases/$billId', body);
      if (res['bill'] is Map<String, dynamic>) {
        final updated = PurchaseBillModel.fromJson(res['bill'] as Map<String, dynamic>);
        final idx = purchaseBills.indexWhere((b) => b.id == billId);
        if (idx >= 0) {
          purchaseBills[idx] = updated;
        } else {
          purchaseBills.insert(0, updated);
        }
        if (companyId.isNotEmpty) {
          unawaited(LocalRepository.savePurchases([updated], companyId));
        }
      }
      notifyListeners();
      unawaited(Future.wait([loadPurchases(), loadAccounting(), loadDashboard()]));
      return (success: true, message: 'Purchase Bill updated and ledger re-balanced.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> revertPurchaseBillPayment(
    String billId, {
    String? reason,
  }) async {
    final companyId = authService.currentCompany?.id ?? '';
    try {
      final res = await apiClient.postJson(
        '/api/v1/purchases/$billId/revert-payment',
        {if (reason != null && reason.isNotEmpty) 'reason': reason},
      );
      if (res['bill'] is Map<String, dynamic>) {
        final updated = PurchaseBillModel.fromJson(res['bill'] as Map<String, dynamic>);
        final idx = purchaseBills.indexWhere((b) => b.id == billId);
        if (idx >= 0) purchaseBills[idx] = updated;
        if (companyId.isNotEmpty) {
          unawaited(LocalRepository.savePurchases([updated], companyId));
        }
      }
      notifyListeners();
      unawaited(Future.wait([loadPurchases(), loadAccounting(), loadDashboard()]));
      return (success: true, message: 'Purchase Bill payment reverted to Unpaid.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> cancelPurchaseBill(
    String billId, {
    String? reason,
  }) async {
    final companyId = authService.currentCompany?.id ?? '';
    try {
      final res = await apiClient.postJson(
        '/api/v1/purchases/$billId/cancel',
        {if (reason != null && reason.isNotEmpty) 'reason': reason},
      );
      if (res['bill'] is Map<String, dynamic>) {
        final updated = PurchaseBillModel.fromJson(res['bill'] as Map<String, dynamic>);
        final idx = purchaseBills.indexWhere((b) => b.id == billId);
        if (idx >= 0) purchaseBills[idx] = updated;
        if (companyId.isNotEmpty) {
          unawaited(LocalRepository.savePurchases([updated], companyId));
        }
      }
      notifyListeners();
      unawaited(Future.wait([loadPurchases(), loadAccounting(), loadDashboard()]));
      return (success: true, message: 'Purchase Bill cancelled & ledger reversed.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  // =========================================================================
  // CREDIT NOTES & VENDOR CREDITS (Phase 2)
  // =========================================================================

  Future<({bool success, String message})> createCreditNote(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final cnId = _nextOutboxUuid();
      final invId = body['invoiceId']?.toString();
      final linkedInv = invId != null ? invoices.where((i) => i.id == invId).firstOrNull : null;
      final custId = body['customerId']?.toString() ?? linkedInv?.customerId;
      final cust = custId != null ? customers.where((c) => c.id == custId).firstOrNull : null;
      final rawItems = (body['items'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? const [];

      double sub = 0.0;
      double tax = 0.0;
      double cogs = 0.0;
      final parsedItems = <CreditNoteItemModel>[];
      final restockItems = body['restockItems'] == true;

      for (final item in rawItems) {
        final q = (item['quantity'] as num?)?.toDouble() ?? 1.0;
        final up = (item['unitPrice'] as num?)?.toDouble() ?? 0.0;
        final rateRaw = (item['taxRate'] as num?)?.toDouble() ?? 0.10;
        final rate = rateRaw > 1.0 ? rateRaw / 100.0 : rateRaw;
        final lineSub = _roundBhd(q * up);
        final lineTax = _roundBhd(lineSub * rate);
        final lineTot = _roundBhd(lineSub + lineTax);
        sub = _roundBhd(sub + lineSub);
        tax = _roundBhd(tax + lineTax);

        final pid = item['productId']?.toString();
        if (restockItems && pid != null) {
          final pIdx = products.indexWhere((p) => p.id == pid);
          if (pIdx >= 0) {
            final prod = products[pIdx];
            cogs = _roundBhd(cogs + _roundBhd(q * prod.purchaseCost));
            prod.stockQuantity += q.round();
            await LocalRepository.saveProducts([prod], companyId);
          }
        }
        parsedItems.add(CreditNoteItemModel(
          productId: pid,
          description: item['description']?.toString() ?? 'Item',
          specifications: item['specifications']?.toString(),
          quantity: q,
          unitPrice: up,
          taxRate: rate,
          taxAmount: lineTax,
          totalAmount: lineTot,
        ));
      }

      final total = _roundBhd(sub + tax);
      final cnNum = 'CN-LOC-${(creditNotes.length + 1).toString().padLeft(4, '0')}';
      final applyImmediately = body['applyImmediately'] == true && linkedInv != null;
      final appliedAmt = applyImmediately ? total.clamp(0.0, linkedInv.balanceDue) : 0.0;
      final status = appliedAmt >= total && total > 0
          ? 'APPLIED'
          : (appliedAmt > 0 ? 'PARTIALLY_APPLIED' : 'ISSUED');

      final cn = CreditNoteModel(
        id: cnId,
        creditNoteNumber: cnNum,
        invoiceId: invId,
        invoiceNumber: linkedInv?.invoiceNumber,
        customerId: custId,
        customerName: cust?.name ?? linkedInv?.customerName ?? 'Walk-in Customer',
        issueDate: DateTime.tryParse(body['issueDate']?.toString() ?? '') ?? DateTime.now(),
        reason: body['reason']?.toString(),
        notes: body['notes']?.toString(),
        templateFamily: body['templateFamily']?.toString() ?? 'APEX_MODERN',
        subtotal: sub,
        taxAmount: tax,
        totalAmount: total,
        appliedAmount: appliedAmt,
        restockItems: restockItems,
        status: status,
        items: parsedItems,
      );

      creditNotes.insert(0, cn);
      await LocalRepository.saveCreditNotes([cn], companyId);

      if (applyImmediately && appliedAmt > 0) {
        linkedInv.creditedAmount = _roundBhd(linkedInv.creditedAmount + appliedAmt);
        linkedInv.status = linkedInv.balanceDue <= 0.001 ? 'Paid' : 'Partially Paid';
        await LocalRepository.saveInvoices([linkedInv], companyId);
      }

      final glLines = <({String accountCode, double debit, double credit, String lineDesc})>[
        (accountCode: '4010', debit: sub, credit: 0.0, lineDesc: 'Credit Note $cnNum revenue reversal'),
        if (tax > 0) (accountCode: '2100', debit: tax, credit: 0.0, lineDesc: 'VAT output reversal ($cnNum)'),
        (accountCode: '1200', debit: 0.0, credit: total, lineDesc: 'AR credit ($cnNum)'),
        if (cogs > 0) ...[
          (accountCode: '1300', debit: cogs, credit: 0.0, lineDesc: 'Restock inventory ($cnNum)'),
          (accountCode: '5010', debit: 0.0, credit: cogs, lineDesc: 'COGS reversal ($cnNum)'),
        ],
      ];
      await _applyLocalJournalPosting(
        companyId: companyId,
        description: 'Credit Note $cnNum (${cn.customerName})',
        sourceTransaction: 'CREDIT_NOTE',
        lines: glLines,
      );

      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'CREDIT_NOTE',
        action: 'CREATE',
        entityId: cnId,
        payload: body,
      );
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Tax Credit Note $cnNum saved locally & posted to GL.');
    }

    try {
      final res = await apiClient.postJson('/api/v1/credit-notes', body);
      await Future.wait([
        loadInvoicingAndCustomers(),
        loadProductsAndInventory(),
        loadAccounting(),
        loadDashboard(),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      final cn = res['creditNote'] is Map ? res['creditNote'] as Map<String, dynamic> : null;
      final cnNum = cn?['creditNoteNumber']?.toString() ?? 'Credit Note';
      return (success: true, message: 'Tax Credit Note $cnNum issued & posted to GL.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> applyCreditNote(
    String creditNoteId,
    String invoiceId,
    double amount,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final cnIdx = creditNotes.indexWhere((c) => c.id == creditNoteId);
      final invIdx = invoices.indexWhere((i) => i.id == invoiceId);
      if (cnIdx >= 0 && invIdx >= 0) {
        final oldCn = creditNotes[cnIdx];
        final inv = invoices[invIdx];
        final applied = _roundBhd(amount);
        final nextApplied = _roundBhd(oldCn.appliedAmount + applied);
        final nextCn = CreditNoteModel(
          id: oldCn.id,
          creditNoteNumber: oldCn.creditNoteNumber,
          invoiceId: oldCn.invoiceId ?? invoiceId,
          invoiceNumber: oldCn.invoiceNumber ?? inv.invoiceNumber,
          customerId: oldCn.customerId,
          customerName: oldCn.customerName,
          issueDate: oldCn.issueDate,
          reason: oldCn.reason,
          notes: oldCn.notes,
          templateFamily: oldCn.templateFamily,
          subtotal: oldCn.subtotal,
          taxAmount: oldCn.taxAmount,
          totalAmount: oldCn.totalAmount,
          appliedAmount: nextApplied,
          restockItems: oldCn.restockItems,
          status: nextApplied >= oldCn.totalAmount - 0.001 ? 'APPLIED' : 'PARTIALLY_APPLIED',
          items: oldCn.items,
          createdAt: oldCn.createdAt,
        );
        creditNotes[cnIdx] = nextCn;
        inv.creditedAmount = _roundBhd(inv.creditedAmount + applied);
        inv.status = inv.balanceDue <= 0.001 ? 'Paid' : 'Partially Paid';
        await Future.wait([
          LocalRepository.saveCreditNotes([nextCn], companyId),
          LocalRepository.saveInvoices([inv], companyId),
          OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: companyId,
            entityType: 'CREDIT_NOTE_APPLY',
            action: 'UPDATE',
            entityId: creditNoteId,
            payload: {'invoiceId': invoiceId, 'amount': applied},
          ),
        ]);
        dataRefreshNotifier.notify(RefreshDomain.invoices);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Credit Note applied to invoice locally.');
      }
    }

    try {
      await apiClient.postJson('/api/v1/credit-notes/$creditNoteId/apply', {
        'invoiceId': invoiceId,
        'amount': amount,
      });
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      return (success: true, message: 'Credit Note applied to invoice.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> refundCreditNote(
    String creditNoteId,
    Map<String, dynamic> body,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final cnIdx = creditNotes.indexWhere((c) => c.id == creditNoteId);
      if (cnIdx >= 0) {
        final oldCn = creditNotes[cnIdx];
        final amt = _roundBhd((body['amount'] as num?)?.toDouble() ?? oldCn.remainingCredit);
        final method = (body['paymentMethod'] ?? 'BANK').toString().toUpperCase();
        final creditCode = method == 'CASH' ? '1010' : '1020';
        final nextApplied = _roundBhd(oldCn.appliedAmount + amt);
        final nextCn = CreditNoteModel(
          id: oldCn.id,
          creditNoteNumber: oldCn.creditNoteNumber,
          invoiceId: oldCn.invoiceId,
          invoiceNumber: oldCn.invoiceNumber,
          customerId: oldCn.customerId,
          customerName: oldCn.customerName,
          issueDate: oldCn.issueDate,
          reason: oldCn.reason,
          notes: oldCn.notes,
          templateFamily: oldCn.templateFamily,
          subtotal: oldCn.subtotal,
          taxAmount: oldCn.taxAmount,
          totalAmount: oldCn.totalAmount,
          appliedAmount: nextApplied,
          restockItems: oldCn.restockItems,
          status: nextApplied >= oldCn.totalAmount - 0.001 ? 'APPLIED' : 'PARTIALLY_APPLIED',
          items: oldCn.items,
          createdAt: oldCn.createdAt,
        );
        creditNotes[cnIdx] = nextCn;
        await LocalRepository.saveCreditNotes([nextCn], companyId);
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Customer Refund (${oldCn.creditNoteNumber})',
          sourceTransaction: 'CREDIT_NOTE_REFUND',
          lines: [
            (accountCode: '1200', debit: amt, credit: 0.0, lineDesc: 'Refund reversal AR (${oldCn.creditNoteNumber})'),
            (accountCode: creditCode, debit: 0.0, credit: amt, lineDesc: 'Refund paid via $method'),
          ],
        );
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'CREDIT_NOTE_REFUND',
          action: 'UPDATE',
          entityId: creditNoteId,
          payload: body,
        );
        dataRefreshNotifier.notify(RefreshDomain.invoices);
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Customer refund recorded locally.');
      }
    }

    try {
      await apiClient.postJson('/api/v1/credit-notes/$creditNoteId/refund', body);
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Customer refund recorded to Cash/Bank & AR.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> voidCreditNote(String creditNoteId, {String? reason}) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final cnIdx = creditNotes.indexWhere((c) => c.id == creditNoteId);
      if (cnIdx >= 0) {
        final oldCn = creditNotes[cnIdx];
        final nextCn = CreditNoteModel(
          id: oldCn.id,
          creditNoteNumber: oldCn.creditNoteNumber,
          invoiceId: oldCn.invoiceId,
          invoiceNumber: oldCn.invoiceNumber,
          customerId: oldCn.customerId,
          customerName: oldCn.customerName,
          issueDate: oldCn.issueDate,
          reason: oldCn.reason,
          notes: oldCn.notes,
          templateFamily: oldCn.templateFamily,
          subtotal: oldCn.subtotal,
          taxAmount: oldCn.taxAmount,
          totalAmount: oldCn.totalAmount,
          appliedAmount: oldCn.appliedAmount,
          restockItems: oldCn.restockItems,
          status: 'VOID',
          items: oldCn.items,
          createdAt: oldCn.createdAt,
        );
        creditNotes[cnIdx] = nextCn;
        await LocalRepository.saveCreditNotes([nextCn], companyId);
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Void Credit Note ${oldCn.creditNoteNumber}',
          sourceTransaction: 'REVERSAL',
          lines: [
            (accountCode: '1200', debit: oldCn.totalAmount, credit: 0.0, lineDesc: 'Void ${oldCn.creditNoteNumber}'),
            (accountCode: '4010', debit: 0.0, credit: oldCn.subtotal, lineDesc: 'Restore revenue'),
            if (oldCn.taxAmount > 0) (accountCode: '2100', debit: 0.0, credit: oldCn.taxAmount, lineDesc: 'Restore VAT'),
          ],
        );
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'CREDIT_NOTE_VOID',
          action: 'DELETE',
          entityId: creditNoteId,
          payload: {if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim()},
        );
        dataRefreshNotifier.notify(RefreshDomain.invoices);
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Credit Note voided locally.');
      }
    }

    try {
      await apiClient.postJson('/api/v1/credit-notes/$creditNoteId/void', {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      await Future.wait([
        loadInvoicingAndCustomers(),
        loadProductsAndInventory(),
        loadAccounting(),
        loadDashboard(),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Credit Note voided & reversing journal posted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> createVendorCredit(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final vcId = _nextOutboxUuid();
      final supId = body['supplierId']?.toString() ?? '';
      final sup = suppliers.where((s) => s.id == supId).firstOrNull;
      final billId = body['billId']?.toString();
      final bill = billId != null ? purchaseBills.where((b) => b.id == billId).firstOrNull : null;
      final rawItems = (body['items'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? const [];

      double sub = 0.0;
      double tax = 0.0;
      final parsedItems = <VendorCreditItemModel>[];
      final reduceStock = body['reduceStock'] == true;

      for (final item in rawItems) {
        final q = (item['quantity'] as num?)?.toDouble() ?? 1.0;
        final uc = (item['unitCost'] as num?)?.toDouble() ?? 0.0;
        final rateRaw = (item['taxRate'] as num?)?.toDouble() ?? 0.10;
        final rate = rateRaw > 1.0 ? rateRaw / 100.0 : rateRaw;
        final net = _roundBhd(q * uc);
        final tAmt = _roundBhd(net * rate);
        final tot = _roundBhd(net + tAmt);
        sub = _roundBhd(sub + net);
        tax = _roundBhd(tax + tAmt);

        final pid = item['productId']?.toString();
        if (reduceStock && pid != null) {
          final pIdx = products.indexWhere((p) => p.id == pid);
          if (pIdx >= 0) {
            products[pIdx].stockQuantity = (products[pIdx].stockQuantity - q.round()).clamp(0, 999999);
            await LocalRepository.saveProducts([products[pIdx]], companyId);
          }
        }
        parsedItems.add(VendorCreditItemModel(
          productId: pid,
          description: item['description']?.toString() ?? 'Item',
          specifications: item['specifications']?.toString(),
          quantity: q,
          unitCost: uc,
          taxRate: rate,
          taxAmount: tAmt,
          totalAmount: tot,
        ));
      }

      final total = _roundBhd(sub + tax);
      final vcNum = 'VC-LOC-${(vendorCredits.length + 1).toString().padLeft(4, '0')}';
      final applyImmediately = body['applyImmediately'] == true && bill != null;
      final appliedAmt = applyImmediately ? total.clamp(0.0, bill.balanceDue) : 0.0;

      final vc = VendorCreditModel(
        id: vcId,
        creditNumber: vcNum,
        billId: billId,
        billNumber: bill?.billNumber,
        supplierId: supId,
        supplierName: sup?.name ?? bill?.vendorCompany ?? 'Supplier',
        issueDate: DateTime.tryParse(body['issueDate']?.toString() ?? '') ?? DateTime.now(),
        reason: body['reason']?.toString(),
        notes: body['notes']?.toString(),
        subtotal: sub,
        taxAmount: tax,
        totalAmount: total,
        appliedAmount: appliedAmt,
        reduceStock: reduceStock,
        status: appliedAmt >= total && total > 0 ? 'APPLIED' : (appliedAmt > 0 ? 'PARTIALLY_APPLIED' : 'OPEN'),
        items: parsedItems,
      );
      vendorCredits.insert(0, vc);
      await LocalRepository.saveVendorCredits([vc], companyId);

      if (applyImmediately && appliedAmt > 0) {
        bill.creditedAmount = _roundBhd(bill.creditedAmount + appliedAmt);
        bill.status = bill.balanceDue <= 0.001 ? 'Paid' : 'Partial';
        await LocalRepository.savePurchases([bill], companyId);
      }

      await _applyLocalJournalPosting(
        companyId: companyId,
        description: 'Vendor Credit $vcNum (${vc.supplierName})',
        sourceTransaction: 'VENDOR_CREDIT',
        lines: [
          (accountCode: '2010', debit: total, credit: 0.0, lineDesc: 'AP debit ($vcNum)'),
          (accountCode: reduceStock ? '1300' : '5010', debit: 0.0, credit: sub, lineDesc: 'Cost/inventory credit ($vcNum)'),
          if (tax > 0) (accountCode: '2110', debit: 0.0, credit: tax, lineDesc: 'VAT input credit ($vcNum)'),
        ],
      );

      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'VENDOR_CREDIT',
        action: 'CREATE',
        entityId: vcId,
        payload: body,
      );
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Vendor Credit $vcNum saved locally.');
    }

    try {
      final res = await apiClient.postJson('/api/v1/vendor-credits', body);
      await Future.wait([
        loadPurchases(),
        loadInvoicingAndCustomers(),
        loadProductsAndInventory(),
        loadAccounting(),
        loadDashboard(),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      final vc = res['vendorCredit'] is Map ? res['vendorCredit'] as Map<String, dynamic> : null;
      final vcNum = vc?['creditNumber']?.toString() ?? 'Vendor Credit';
      return (success: true, message: 'Vendor Credit $vcNum recorded to GL.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> applyVendorCredit(
    String vendorCreditId,
    String billId,
    double amount,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final vcIdx = vendorCredits.indexWhere((v) => v.id == vendorCreditId);
      final billIdx = purchaseBills.indexWhere((b) => b.id == billId);
      if (vcIdx >= 0 && billIdx >= 0) {
        final oldVc = vendorCredits[vcIdx];
        final bill = purchaseBills[billIdx];
        final applied = _roundBhd(amount);
        final nextApplied = _roundBhd(oldVc.appliedAmount + applied);
        final nextVc = VendorCreditModel(
          id: oldVc.id,
          creditNumber: oldVc.creditNumber,
          billId: oldVc.billId ?? billId,
          billNumber: oldVc.billNumber ?? bill.billNumber,
          supplierId: oldVc.supplierId,
          supplierName: oldVc.supplierName,
          issueDate: oldVc.issueDate,
          reason: oldVc.reason,
          notes: oldVc.notes,
          subtotal: oldVc.subtotal,
          taxAmount: oldVc.taxAmount,
          totalAmount: oldVc.totalAmount,
          appliedAmount: nextApplied,
          reduceStock: oldVc.reduceStock,
          status: nextApplied >= oldVc.totalAmount - 0.001 ? 'APPLIED' : 'PARTIALLY_APPLIED',
          items: oldVc.items,
          createdAt: oldVc.createdAt,
        );
        vendorCredits[vcIdx] = nextVc;
        bill.creditedAmount = _roundBhd(bill.creditedAmount + applied);
        bill.status = bill.balanceDue <= 0.001 ? 'Paid' : 'Partial';
        await Future.wait([
          LocalRepository.saveVendorCredits([nextVc], companyId),
          LocalRepository.savePurchases([bill], companyId),
          OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: companyId,
            entityType: 'VENDOR_CREDIT_APPLY',
            action: 'UPDATE',
            entityId: vendorCreditId,
            payload: {'billId': billId, 'amount': applied},
          ),
        ]);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Vendor Credit applied to Purchase Bill locally.');
      }
    }

    try {
      await apiClient.postJson('/api/v1/vendor-credits/$vendorCreditId/apply', {
        'billId': billId,
        'amount': amount,
      });
      await Future.wait([loadPurchases(), loadAccounting(), loadDashboard()]);
      return (success: true, message: 'Vendor Credit applied to Purchase Bill.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> refundVendorCredit(
    String vendorCreditId,
    Map<String, dynamic> body,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final vcIdx = vendorCredits.indexWhere((v) => v.id == vendorCreditId);
      if (vcIdx >= 0) {
        final oldVc = vendorCredits[vcIdx];
        final amt = _roundBhd((body['amount'] as num?)?.toDouble() ?? oldVc.remainingCredit);
        final method = (body['paymentMethod'] ?? 'BANK').toString().toUpperCase();
        final debitCode = method == 'CASH' ? '1010' : '1020';
        final nextApplied = _roundBhd(oldVc.appliedAmount + amt);
        final nextVc = VendorCreditModel(
          id: oldVc.id,
          creditNumber: oldVc.creditNumber,
          billId: oldVc.billId,
          billNumber: oldVc.billNumber,
          supplierId: oldVc.supplierId,
          supplierName: oldVc.supplierName,
          issueDate: oldVc.issueDate,
          reason: oldVc.reason,
          notes: oldVc.notes,
          subtotal: oldVc.subtotal,
          taxAmount: oldVc.taxAmount,
          totalAmount: oldVc.totalAmount,
          appliedAmount: nextApplied,
          reduceStock: oldVc.reduceStock,
          status: nextApplied >= oldVc.totalAmount - 0.001 ? 'APPLIED' : 'PARTIALLY_APPLIED',
          items: oldVc.items,
          createdAt: oldVc.createdAt,
        );
        vendorCredits[vcIdx] = nextVc;
        await LocalRepository.saveVendorCredits([nextVc], companyId);
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Supplier Refund (${oldVc.creditNumber})',
          sourceTransaction: 'VENDOR_CREDIT_REFUND',
          lines: [
            (accountCode: debitCode, debit: amt, credit: 0.0, lineDesc: 'Refund received via $method'),
            (accountCode: '2010', debit: 0.0, credit: amt, lineDesc: 'AP refund offset (${oldVc.creditNumber})'),
          ],
        );
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'VENDOR_CREDIT_REFUND',
          action: 'UPDATE',
          entityId: vendorCreditId,
          payload: body,
        );
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Supplier refund recorded locally.');
      }
    }

    try {
      await apiClient.postJson('/api/v1/vendor-credits/$vendorCreditId/refund', body);
      await Future.wait([loadPurchases(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Supplier refund recorded to Cash/Bank & AP.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> voidVendorCredit(String vendorCreditId, {String? reason}) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final vcIdx = vendorCredits.indexWhere((v) => v.id == vendorCreditId);
      if (vcIdx >= 0) {
        final oldVc = vendorCredits[vcIdx];
        final nextVc = VendorCreditModel(
          id: oldVc.id,
          creditNumber: oldVc.creditNumber,
          billId: oldVc.billId,
          billNumber: oldVc.billNumber,
          supplierId: oldVc.supplierId,
          supplierName: oldVc.supplierName,
          issueDate: oldVc.issueDate,
          reason: oldVc.reason,
          notes: oldVc.notes,
          subtotal: oldVc.subtotal,
          taxAmount: oldVc.taxAmount,
          totalAmount: oldVc.totalAmount,
          appliedAmount: oldVc.appliedAmount,
          reduceStock: oldVc.reduceStock,
          status: 'VOID',
          items: oldVc.items,
          createdAt: oldVc.createdAt,
        );
        vendorCredits[vcIdx] = nextVc;
        await LocalRepository.saveVendorCredits([nextVc], companyId);
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Void Vendor Credit ${oldVc.creditNumber}',
          sourceTransaction: 'REVERSAL',
          lines: [
            (accountCode: '5010', debit: oldVc.subtotal, credit: 0.0, lineDesc: 'Reverse credit (${oldVc.creditNumber})'),
            if (oldVc.taxAmount > 0) (accountCode: '2110', debit: oldVc.taxAmount, credit: 0.0, lineDesc: 'Restore VAT'),
            (accountCode: '2010', debit: 0.0, credit: oldVc.totalAmount, lineDesc: 'Restore AP (${oldVc.creditNumber})'),
          ],
        );
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'VENDOR_CREDIT_VOID',
          action: 'DELETE',
          entityId: vendorCreditId,
          payload: {if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim()},
        );
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Vendor Credit voided locally.');
      }
    }

    try {
      await apiClient.postJson('/api/v1/vendor-credits/$vendorCreditId/void', {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      await Future.wait([
        loadPurchases(),
        loadProductsAndInventory(),
        loadAccounting(),
        loadDashboard(),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Vendor Credit voided & reversing journal posted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  // ── Estimates / Quotes (Phase 3) ────────────────────────────────────────────

  Future<({bool success, String message, EstimateModel? estimate})> createEstimate(
    Map<String, dynamic> body,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final estId = _nextOutboxUuid();
      final custId = body['customerId']?.toString();
      final cust = custId != null ? customers.where((c) => c.id == custId).firstOrNull : null;
      final rawItems = (body['items'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? const [];
      double sub = 0.0;
      double tax = 0.0;
      final parsed = <EstimateItemModel>[];
      for (final i in rawItems) {
        final q = (i['quantity'] as num?)?.toDouble() ?? 1.0;
        final up = (i['unitPrice'] as num?)?.toDouble() ?? 0.0;
        final disc = (i['discountAmount'] as num?)?.toDouble() ?? 0.0;
        final rateRaw = (i['taxRate'] as num?)?.toDouble() ?? 0.10;
        final rate = rateRaw > 1.0 ? rateRaw / 100.0 : rateRaw;
        final lineNet = _roundBhd((q * up) - disc);
        final lineTax = _roundBhd(lineNet * rate);
        sub = _roundBhd(sub + lineNet);
        tax = _roundBhd(tax + lineTax);
        parsed.add(EstimateItemModel(
          productId: i['productId']?.toString(),
          description: i['description']?.toString() ?? 'Item',
          specifications: i['specifications']?.toString(),
          quantity: q,
          unitPrice: up,
          discountAmount: disc,
          taxRate: rate,
          taxAmount: lineTax,
          totalAmount: _roundBhd(lineNet + lineTax),
        ));
      }
      final estNum = 'EST-LOC-${(estimates.length + 1).toString().padLeft(4, '0')}';
      final est = EstimateModel(
        id: estId,
        estimateNumber: estNum,
        customerId: custId,
        customerName: cust?.name ?? 'Walk-in Customer',
        orderNumber: body['orderNumber']?.toString(),
        subject: body['subject']?.toString(),
        issueDate: DateTime.tryParse(body['issueDate']?.toString() ?? '') ?? DateTime.now(),
        expiryDate: DateTime.tryParse(body['expiryDate']?.toString() ?? '') ?? DateTime.now().add(const Duration(days: 30)),
        templateFamily: body['templateFamily']?.toString() ?? 'APEX_MODERN',
        isTaxInclusive: body['isTaxInclusive'] == true,
        subtotal: sub,
        taxAmount: tax,
        totalAmount: _roundBhd(sub + tax),
        customerNotes: body['customerNotes']?.toString(),
        terms: body['terms']?.toString(),
        status: (body['status'] ?? 'DRAFT').toString().toUpperCase(),
        items: parsed,
      );
      estimates.insert(0, est);
      await LocalRepository.saveEstimates([est], companyId);
      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'ESTIMATE',
        action: 'CREATE',
        entityId: estId,
        payload: body,
      );
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Estimate $estNum saved locally.', estimate: est);
    }

    try {
      final res = await apiClient.postJson('/api/v1/estimates', body);
      await loadInvoicingAndCustomers();
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      final raw = res['estimate'] is Map ? res['estimate'] as Map<String, dynamic> : null;
      final est = raw != null ? EstimateModel.fromJson(raw) : null;
      return (
        success: true,
        message: 'Estimate ${est?.estimateNumber ?? ''} saved (non-posting).',
        estimate: est,
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message, estimate: null);
    }
  }

  Future<({bool success, String message})> updateEstimate(
    String estimateId,
    Map<String, dynamic> body,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = estimates.indexWhere((e) => e.id == estimateId);
      if (idx >= 0) {
        final oldEst = estimates[idx];
        final rawItems = (body['items'] as List?)?.whereType<Map<String, dynamic>>().toList();
        List<EstimateItemModel> items = oldEst.items;
        double sub = oldEst.subtotal;
        double tax = oldEst.taxAmount;
        if (rawItems != null) {
          sub = 0.0;
          tax = 0.0;
          items = rawItems.map((i) {
            final q = (i['quantity'] as num?)?.toDouble() ?? 1.0;
            final up = (i['unitPrice'] as num?)?.toDouble() ?? 0.0;
            final disc = (i['discountAmount'] as num?)?.toDouble() ?? 0.0;
            final rateRaw = (i['taxRate'] as num?)?.toDouble() ?? 0.10;
            final rate = rateRaw > 1.0 ? rateRaw / 100.0 : rateRaw;
            final net = _roundBhd((q * up) - disc);
            final t = _roundBhd(net * rate);
            sub = _roundBhd(sub + net);
            tax = _roundBhd(tax + t);
            return EstimateItemModel(
              productId: i['productId']?.toString(),
              description: i['description']?.toString() ?? 'Item',
              specifications: i['specifications']?.toString(),
              quantity: q,
              unitPrice: up,
              discountAmount: disc,
              taxRate: rate,
              taxAmount: t,
              totalAmount: _roundBhd(net + t),
            );
          }).toList();
        }
        final updated = EstimateModel(
          id: oldEst.id,
          estimateNumber: oldEst.estimateNumber,
          customerId: body['customerId']?.toString() ?? oldEst.customerId,
          customerName: oldEst.customerName,
          orderNumber: body['orderNumber']?.toString() ?? oldEst.orderNumber,
          subject: body['subject']?.toString() ?? oldEst.subject,
          issueDate: oldEst.issueDate,
          expiryDate: DateTime.tryParse(body['expiryDate']?.toString() ?? '') ?? oldEst.expiryDate,
          templateFamily: body['templateFamily']?.toString() ?? oldEst.templateFamily,
          isTaxInclusive: body['isTaxInclusive'] as bool? ?? oldEst.isTaxInclusive,
          subtotal: sub,
          taxAmount: tax,
          totalAmount: _roundBhd(sub + tax),
          customerNotes: body['customerNotes']?.toString() ?? oldEst.customerNotes,
          terms: body['terms']?.toString() ?? oldEst.terms,
          status: oldEst.status,
          convertedInvoiceId: oldEst.convertedInvoiceId,
          items: items,
          createdAt: oldEst.createdAt,
        );
        estimates[idx] = updated;
        await Future.wait([
          LocalRepository.saveEstimates([updated], companyId),
          OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: companyId,
            entityType: 'ESTIMATE',
            action: 'UPDATE',
            entityId: estimateId,
            payload: body,
          ),
        ]);
        dataRefreshNotifier.notify(RefreshDomain.invoices);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Estimate updated locally.');
      }
    }

    try {
      await apiClient.patchJson('/api/v1/estimates/$estimateId', body);
      await loadInvoicingAndCustomers();
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      return (success: true, message: 'Estimate updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateEstimateStatus(
    String estimateId,
    String status,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = estimates.indexWhere((e) => e.id == estimateId);
      if (idx >= 0) {
        final oldEst = estimates[idx];
        final updated = EstimateModel(
          id: oldEst.id,
          estimateNumber: oldEst.estimateNumber,
          customerId: oldEst.customerId,
          customerName: oldEst.customerName,
          orderNumber: oldEst.orderNumber,
          subject: oldEst.subject,
          issueDate: oldEst.issueDate,
          expiryDate: oldEst.expiryDate,
          templateFamily: oldEst.templateFamily,
          isTaxInclusive: oldEst.isTaxInclusive,
          subtotal: oldEst.subtotal,
          taxAmount: oldEst.taxAmount,
          totalAmount: oldEst.totalAmount,
          customerNotes: oldEst.customerNotes,
          terms: oldEst.terms,
          status: status.toUpperCase(),
          convertedInvoiceId: oldEst.convertedInvoiceId,
          items: oldEst.items,
          createdAt: oldEst.createdAt,
        );
        estimates[idx] = updated;
        await Future.wait([
          LocalRepository.saveEstimates([updated], companyId),
          OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: companyId,
            entityType: 'ESTIMATE_STATUS',
            action: 'UPDATE',
            entityId: estimateId,
            payload: {'status': status.toUpperCase()},
          ),
        ]);
        dataRefreshNotifier.notify(RefreshDomain.invoices);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Estimate marked as $status locally.');
      }
    }

    try {
      await apiClient.patchJson('/api/v1/estimates/$estimateId/status', {'status': status});
      await loadInvoicingAndCustomers();
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      return (success: true, message: 'Estimate marked as $status.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message, InvoiceModel? invoice})> convertEstimateToInvoice(
    String estimateId, {
    Map<String, dynamic>? options,
  }) async {
    try {
      final res = await apiClient.postJson('/api/v1/estimates/$estimateId/convert', options ?? {});
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      final rawInv = res['invoice'] is Map ? res['invoice'] as Map<String, dynamic> : null;
      final inv = rawInv != null ? InvoiceModel.fromJson(rawInv) : null;
      return (
        success: true,
        message: 'Converted to Tax Invoice ${inv?.invoiceNumber ?? ''} & posted to GL.',
        invoice: inv,
      );
    } on ApiException catch (e) {
      if ((e.statusCode == 0 || e.statusCode >= 500) && LocalDatabase.isInitialized) {
        final est = estimates.where((e) => e.id == estimateId).firstOrNull;
        if (est != null) {
          final invRes = await createInvoice({
            if (est.customerId != null) 'customerId': est.customerId,
            'dueDate': DateTime.now().add(const Duration(days: 14)).toIso8601String(),
            'notes': est.customerNotes ?? 'Converted offline from ${est.estimateNumber}',
            'items': est.items
                .map((i) => {
                      if (i.productId != null) 'productId': i.productId,
                      'description': i.description,
                      if (i.specifications != null) 'specifications': i.specifications,
                      'quantity': i.quantity,
                      'unitPrice': i.unitPrice,
                      'taxRate': i.taxRate,
                    })
                .toList(),
          });
          if (invRes.success) {
            await updateEstimateStatus(estimateId, 'CONVERTED');
            return (
              success: true,
              message: 'Converted offline to Invoice & queued for cloud sync.',
              invoice: invoices.isNotEmpty ? invoices.first : null,
            );
          }
        }
      }
      return (success: false, message: e.message, invoice: null);
    }
  }

  // ── Purchase Orders (Phase 3) ───────────────────────────────────────────────

  Future<({bool success, String message, PurchaseOrderModel? purchaseOrder})> createPurchaseOrder(
    Map<String, dynamic> body,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final poId = _nextOutboxUuid();
      final supId = body['supplierId']?.toString() ?? '';
      final sup = suppliers.where((s) => s.id == supId).firstOrNull;
      final rawItems = (body['items'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? const [];
      double sub = 0.0;
      double tax = 0.0;
      final parsed = <PurchaseOrderItemModel>[];
      for (final i in rawItems) {
        final q = (i['quantity'] as num?)?.toDouble() ?? 1.0;
        final uc = (i['unitCost'] as num?)?.toDouble() ?? 0.0;
        final rateRaw = (i['taxRate'] as num?)?.toDouble() ?? 0.10;
        final rate = rateRaw > 1.0 ? rateRaw / 100.0 : rateRaw;
        final net = _roundBhd(q * uc);
        final t = _roundBhd(net * rate);
        sub = _roundBhd(sub + net);
        tax = _roundBhd(tax + t);
        parsed.add(PurchaseOrderItemModel(
          productId: i['productId']?.toString(),
          description: i['description']?.toString() ?? 'Item',
          specifications: i['specifications']?.toString(),
          quantity: q,
          unitCost: uc,
          taxRate: rate,
          taxAmount: t,
          totalAmount: _roundBhd(net + t),
        ));
      }
      final poNum = 'PO-LOC-${(purchaseOrders.length + 1).toString().padLeft(4, '0')}';
      final po = PurchaseOrderModel(
        id: poId,
        poNumber: poNum,
        supplierId: supId,
        supplierName: sup?.name ?? 'Supplier',
        expenseAccountId: body['expenseAccountId']?.toString(),
        orderDate: DateTime.tryParse(body['orderDate']?.toString() ?? '') ?? DateTime.now(),
        expectedDate: body['expectedDate'] != null ? DateTime.tryParse(body['expectedDate'].toString()) : null,
        subtotal: sub,
        taxAmount: tax,
        totalAmount: _roundBhd(sub + tax),
        notes: body['notes']?.toString(),
        terms: body['terms']?.toString(),
        status: (body['status'] ?? 'ISSUED').toString().toUpperCase(),
        items: parsed,
      );
      purchaseOrders.insert(0, po);
      await LocalRepository.savePurchaseOrders([po], companyId);
      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'PURCHASE_ORDER',
        action: 'CREATE',
        entityId: poId,
        payload: body,
      );
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Purchase Order $poNum saved locally.', purchaseOrder: po);
    }

    try {
      final res = await apiClient.postJson('/api/v1/purchase-orders', body);
      await loadPurchases();
      final raw = res['purchaseOrder'] is Map ? res['purchaseOrder'] as Map<String, dynamic> : null;
      final po = raw != null ? PurchaseOrderModel.fromJson(raw) : null;
      return (
        success: true,
        message: 'Purchase Order ${po?.poNumber ?? ''} created (non-posting).',
        purchaseOrder: po,
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message, purchaseOrder: null);
    }
  }

  Future<({bool success, String message})> updatePurchaseOrderStatus(
    String poId,
    String status,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = purchaseOrders.indexWhere((p) => p.id == poId);
      if (idx >= 0) {
        final oldPo = purchaseOrders[idx];
        final updated = PurchaseOrderModel(
          id: oldPo.id,
          poNumber: oldPo.poNumber,
          supplierId: oldPo.supplierId,
          supplierName: oldPo.supplierName,
          expenseAccountId: oldPo.expenseAccountId,
          expenseAccountCode: oldPo.expenseAccountCode,
          expenseAccountName: oldPo.expenseAccountName,
          orderDate: oldPo.orderDate,
          expectedDate: oldPo.expectedDate,
          subtotal: oldPo.subtotal,
          taxAmount: oldPo.taxAmount,
          totalAmount: oldPo.totalAmount,
          notes: oldPo.notes,
          terms: oldPo.terms,
          status: status.toUpperCase(),
          convertedBillId: oldPo.convertedBillId,
          items: oldPo.items,
          createdAt: oldPo.createdAt,
        );
        purchaseOrders[idx] = updated;
        await Future.wait([
          LocalRepository.savePurchaseOrders([updated], companyId),
          OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: companyId,
            entityType: 'PURCHASE_ORDER_STATUS',
            action: 'UPDATE',
            entityId: poId,
            payload: {'status': status.toUpperCase()},
          ),
        ]);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Purchase Order marked as $status locally.');
      }
    }

    try {
      await apiClient.patchJson('/api/v1/purchase-orders/$poId/status', {'status': status});
      await loadPurchases();
      return (success: true, message: 'Purchase Order marked as $status.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message, PurchaseBillModel? bill})> convertPurchaseOrderToBill(
    String poId, {
    String paymentSource = 'CREDIT',
    bool updateStock = true,
    String? notes,
  }) async {
    try {
      final res = await apiClient.postJson('/api/v1/purchase-orders/$poId/convert', {
        'paymentSource': paymentSource,
        'updateStock': updateStock,
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      });
      await Future.wait([
        loadPurchases(),
        loadProductsAndInventory(),
        loadAccounting(),
        loadDashboard(),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      final rawBill = res['bill'] is Map ? res['bill'] as Map<String, dynamic> : null;
      final bill = rawBill != null ? PurchaseBillModel.fromJson(rawBill) : null;
      return (
        success: true,
        message: 'Converted to Bill ${bill?.billNumber ?? ''} & posted to GL.',
        bill: bill,
      );
    } on ApiException catch (e) {
      if ((e.statusCode == 0 || e.statusCode >= 500) && LocalDatabase.isInitialized) {
        final po = purchaseOrders.where((p) => p.id == poId).firstOrNull;
        if (po != null) {
          final billRes = await createPurchaseBill({
            'supplierId': po.supplierId,
            'paymentSource': paymentSource,
            'dueDate': DateTime.now().add(const Duration(days: 14)).toIso8601String(),
            if (notes != null) 'notes': notes,
            'items': po.items
                .map((i) => {
                      if (i.productId != null) 'productId': i.productId,
                      'description': i.description,
                      'quantity': i.quantity,
                      'unitCost': i.unitCost,
                      'taxRate': i.taxRate,
                    })
                .toList(),
          });
          if (billRes.success) {
            await updatePurchaseOrderStatus(poId, 'BILLED');
            return (
              success: true,
              message: 'Converted offline to Purchase Bill & queued for cloud sync.',
              bill: purchaseBills.isNotEmpty ? purchaseBills.first : null,
            );
          }
        }
      }
      return (success: false, message: e.message, bill: null);
    }
  }

  // ── Vouchers & Delivery Notes (Phase 4) ────────────────────────────────────

  Future<({bool success, String message, ReceiptVoucherModel? voucher})> createReceiptVoucher(
    Map<String, dynamic> body,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final rvId = _nextOutboxUuid();
      final invId = body['invoiceId']?.toString();
      final inv = invId != null ? invoices.where((i) => i.id == invId).firstOrNull : null;
      final custId = body['customerId']?.toString() ?? inv?.customerId;
      final cust = custId != null ? customers.where((c) => c.id == custId).firstOrNull : null;
      final amt = _roundBhd((body['amount'] as num?)?.toDouble() ?? 0.0);
      final method = (body['paymentMethod'] ?? 'BANK').toString().toUpperCase();
      final cashShare = method == 'CASH'
          ? amt
          : (method == 'SPLIT' ? _roundBhd((body['cashAmount'] as num?)?.toDouble() ?? 0.0) : 0.0);
      final bankShare = method == 'BANK' ? amt : _roundBhd(amt - cashShare);
      final rvNum = 'RV-LOC-${(receiptVouchers.length + 1).toString().padLeft(4, '0')}';

      final rv = ReceiptVoucherModel(
        id: rvId,
        voucherNumber: rvNum,
        customerId: custId,
        customerName: cust?.name ?? body['receivedFrom']?.toString() ?? inv?.customerName ?? 'Customer',
        invoiceId: invId,
        invoiceNumber: inv?.invoiceNumber,
        issueDate: DateTime.tryParse(body['issueDate']?.toString() ?? '') ?? DateTime.now(),
        paymentMethod: method,
        cashAmount: cashShare,
        bankAmount: bankShare,
        amount: amt,
        receivedFrom: body['receivedFrom']?.toString(),
        reference: body['reference']?.toString(),
        notes: body['notes']?.toString(),
        status: 'POSTED',
      );
      receiptVouchers.insert(0, rv);
      await LocalRepository.saveReceiptVouchers([rv], companyId);

      if (inv != null) {
        inv.paidAmount = _roundBhd(inv.paidAmount + amt);
        inv.status = inv.balanceDue <= 0.001 ? 'Paid' : 'Partially Paid';
        await LocalRepository.saveInvoices([inv], companyId);
      }

      await _applyLocalJournalPosting(
        companyId: companyId,
        description: 'Receipt Voucher $rvNum (${rv.customerName})',
        sourceTransaction: 'RECEIPT_VOUCHER',
        lines: [
          if (cashShare > 0) (accountCode: '1010', debit: cashShare, credit: 0.0, lineDesc: 'Cash receipt ($rvNum)'),
          if (bankShare > 0) (accountCode: '1020', debit: bankShare, credit: 0.0, lineDesc: 'Bank receipt ($rvNum)'),
          (accountCode: '1200', debit: 0.0, credit: amt, lineDesc: 'AR settlement ($rvNum)'),
        ],
      );

      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'RECEIPT_VOUCHER',
        action: 'CREATE',
        entityId: rvId,
        payload: body,
      );
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Receipt Voucher $rvNum saved locally.', voucher: rv);
    }

    try {
      final res = await apiClient.postJson('/api/v1/vouchers/receipt', body);
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      final raw = res['receiptVoucher'] is Map ? res['receiptVoucher'] as Map<String, dynamic> : null;
      final rv = raw != null ? ReceiptVoucherModel.fromJson(raw) : null;
      return (
        success: true,
        message: 'Receipt Voucher ${rv?.voucherNumber ?? ''} posted to GL.',
        voucher: rv,
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message, voucher: null);
    }
  }

  Future<({bool success, String message})> voidReceiptVoucher(String id, {String? reason}) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = receiptVouchers.indexWhere((v) => v.id == id);
      if (idx >= 0) {
        final old = receiptVouchers[idx];
        final next = ReceiptVoucherModel(
          id: old.id,
          voucherNumber: old.voucherNumber,
          customerId: old.customerId,
          customerName: old.customerName,
          invoiceId: old.invoiceId,
          invoiceNumber: old.invoiceNumber,
          issueDate: old.issueDate,
          paymentMethod: old.paymentMethod,
          cashAmount: old.cashAmount,
          bankAmount: old.bankAmount,
          amount: old.amount,
          receivedFrom: old.receivedFrom,
          reference: old.reference,
          notes: old.notes,
          status: 'VOID',
          journalEntryNumber: old.journalEntryNumber,
          createdAt: old.createdAt,
        );
        receiptVouchers[idx] = next;
        await LocalRepository.saveReceiptVouchers([next], companyId);
        if (old.invoiceId != null) {
          final inv = invoices.where((i) => i.id == old.invoiceId).firstOrNull;
          if (inv != null) {
            inv.paidAmount = _roundBhd((inv.paidAmount - old.amount).clamp(0.0, inv.totalAmount));
            inv.status = inv.paidAmount <= 0.001 ? 'Issued' : 'Partially Paid';
            await LocalRepository.saveInvoices([inv], companyId);
          }
        }
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Void Receipt Voucher ${old.voucherNumber}',
          sourceTransaction: 'REVERSAL',
          lines: [
            (accountCode: '1200', debit: old.amount, credit: 0.0, lineDesc: 'Restore AR (${old.voucherNumber})'),
            if (old.cashAmount > 0) (accountCode: '1010', debit: 0.0, credit: old.cashAmount, lineDesc: 'Reverse cash'),
            if (old.bankAmount > 0) (accountCode: '1020', debit: 0.0, credit: old.bankAmount, lineDesc: 'Reverse bank'),
          ],
        );
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'RECEIPT_VOUCHER_VOID',
          action: 'DELETE',
          entityId: id,
          payload: {if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim()},
        );
        dataRefreshNotifier.notify(RefreshDomain.invoices);
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Receipt Voucher voided locally.');
      }
    }

    try {
      await apiClient.postJson('/api/v1/vouchers/receipt/$id/void', {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      await Future.wait([loadInvoicingAndCustomers(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Receipt Voucher voided & reversed in GL.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message, PaymentVoucherModel? voucher})> createPaymentVoucher(
    Map<String, dynamic> body,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final pvId = _nextOutboxUuid();
      final billId = body['billId']?.toString();
      final bill = billId != null ? purchaseBills.where((b) => b.id == billId).firstOrNull : null;
      final supId = body['supplierId']?.toString() ?? bill?.supplierId;
      final sup = supId != null ? suppliers.where((s) => s.id == supId).firstOrNull : null;
      final amt = _roundBhd((body['amount'] as num?)?.toDouble() ?? 0.0);
      final method = (body['paymentMethod'] ?? 'BANK').toString().toUpperCase();
      final cashShare = method == 'CASH'
          ? amt
          : (method == 'SPLIT' ? _roundBhd((body['cashAmount'] as num?)?.toDouble() ?? 0.0) : 0.0);
      final bankShare = method == 'BANK' ? amt : _roundBhd(amt - cashShare);
      final pvNum = 'PV-LOC-${(paymentVouchers.length + 1).toString().padLeft(4, '0')}';

      final pv = PaymentVoucherModel(
        id: pvId,
        voucherNumber: pvNum,
        supplierId: supId,
        supplierName: sup?.name ?? body['paidTo']?.toString() ?? bill?.vendorCompany ?? 'Supplier',
        billId: billId,
        billNumber: bill?.billNumber,
        expenseAccountId: body['expenseAccountId']?.toString(),
        issueDate: DateTime.tryParse(body['issueDate']?.toString() ?? '') ?? DateTime.now(),
        paymentMethod: method,
        cashAmount: cashShare,
        bankAmount: bankShare,
        amount: amt,
        paidTo: body['paidTo']?.toString(),
        reference: body['reference']?.toString(),
        notes: body['notes']?.toString(),
        status: 'POSTED',
      );
      paymentVouchers.insert(0, pv);
      await LocalRepository.savePaymentVouchers([pv], companyId);

      if (bill != null) {
        bill.paidAmount = _roundBhd(bill.paidAmount + amt);
        bill.status = bill.balanceDue <= 0.001 ? 'Paid' : 'Partial';
        await LocalRepository.savePurchases([bill], companyId);
      }

      final debitCode = (bill == null && pv.expenseAccountId != null)
          ? (chartOfAccounts.where((a) => a.id == pv.expenseAccountId).firstOrNull?.code ?? '2010')
          : '2010';
      await _applyLocalJournalPosting(
        companyId: companyId,
        description: 'Payment Voucher $pvNum (${pv.supplierName})',
        sourceTransaction: 'PAYMENT_VOUCHER',
        lines: [
          (accountCode: debitCode, debit: amt, credit: 0.0, lineDesc: 'Disbursement ($pvNum)'),
          if (cashShare > 0) (accountCode: '1010', debit: 0.0, credit: cashShare, lineDesc: 'Cash paid ($pvNum)'),
          if (bankShare > 0) (accountCode: '1020', debit: 0.0, credit: bankShare, lineDesc: 'Bank paid ($pvNum)'),
        ],
      );

      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'PAYMENT_VOUCHER',
        action: 'CREATE',
        entityId: pvId,
        payload: body,
      );
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Payment Voucher $pvNum saved locally.', voucher: pv);
    }

    try {
      final res = await apiClient.postJson('/api/v1/vouchers/payment', body);
      await Future.wait([loadPurchases(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      final raw = res['paymentVoucher'] is Map ? res['paymentVoucher'] as Map<String, dynamic> : null;
      final pv = raw != null ? PaymentVoucherModel.fromJson(raw) : null;
      return (
        success: true,
        message: 'Payment Voucher ${pv?.voucherNumber ?? ''} posted to GL.',
        voucher: pv,
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message, voucher: null);
    }
  }

  Future<({bool success, String message})> voidPaymentVoucher(String id, {String? reason}) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = paymentVouchers.indexWhere((v) => v.id == id);
      if (idx >= 0) {
        final old = paymentVouchers[idx];
        final next = PaymentVoucherModel(
          id: old.id,
          voucherNumber: old.voucherNumber,
          supplierId: old.supplierId,
          supplierName: old.supplierName,
          billId: old.billId,
          billNumber: old.billNumber,
          expenseAccountId: old.expenseAccountId,
          expenseAccountCode: old.expenseAccountCode,
          expenseAccountName: old.expenseAccountName,
          issueDate: old.issueDate,
          paymentMethod: old.paymentMethod,
          cashAmount: old.cashAmount,
          bankAmount: old.bankAmount,
          amount: old.amount,
          paidTo: old.paidTo,
          reference: old.reference,
          notes: old.notes,
          status: 'VOID',
          journalEntryNumber: old.journalEntryNumber,
          createdAt: old.createdAt,
        );
        paymentVouchers[idx] = next;
        await LocalRepository.savePaymentVouchers([next], companyId);
        if (old.billId != null) {
          final bill = purchaseBills.where((b) => b.id == old.billId).firstOrNull;
          if (bill != null) {
            bill.paidAmount = _roundBhd((bill.paidAmount - old.amount).clamp(0.0, bill.totalAmount));
            bill.status = bill.paidAmount <= 0.001 ? 'Pending' : 'Partial';
            await LocalRepository.savePurchases([bill], companyId);
          }
        }
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Void Payment Voucher ${old.voucherNumber}',
          sourceTransaction: 'REVERSAL',
          lines: [
            if (old.cashAmount > 0) (accountCode: '1010', debit: old.cashAmount, credit: 0.0, lineDesc: 'Restore cash'),
            if (old.bankAmount > 0) (accountCode: '1020', debit: old.bankAmount, credit: 0.0, lineDesc: 'Restore bank'),
            (accountCode: '2010', debit: 0.0, credit: old.amount, lineDesc: 'Restore AP (${old.voucherNumber})'),
          ],
        );
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'PAYMENT_VOUCHER_VOID',
          action: 'DELETE',
          entityId: id,
          payload: {if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim()},
        );
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Payment Voucher voided locally.');
      }
    }

    try {
      await apiClient.postJson('/api/v1/vouchers/payment/$id/void', {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      await Future.wait([loadPurchases(), loadAccounting(), loadDashboard()]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Payment Voucher voided & reversed in GL.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message, DeliveryNoteModel? deliveryNote})> createDeliveryNote(
    Map<String, dynamic> body,
  ) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final dnId = _nextOutboxUuid();
      final invId = body['invoiceId']?.toString();
      final inv = invId != null ? invoices.where((i) => i.id == invId).firstOrNull : null;
      final custId = body['customerId']?.toString() ?? inv?.customerId;
      final cust = custId != null ? customers.where((c) => c.id == custId).firstOrNull : null;
      final rawItems = (body['items'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? const [];
      final items = rawItems
          .map((i) => DeliveryNoteItemModel(
                productId: i['productId']?.toString(),
                description: i['description']?.toString() ?? 'Item',
                specifications: i['specifications']?.toString(),
                orderedQty: (i['orderedQty'] as num?)?.toDouble() ?? 1.0,
                dispatchedQty: (i['dispatchedQty'] as num?)?.toDouble() ?? 1.0,
              ))
          .toList();
      final dnNum = 'DN-LOC-${(deliveryNotes.length + 1).toString().padLeft(4, '0')}';
      final dn = DeliveryNoteModel(
        id: dnId,
        dnNumber: dnNum,
        invoiceId: invId,
        invoiceNumber: inv?.invoiceNumber,
        customerId: custId,
        customerName: cust?.name ?? inv?.customerName ?? 'Walk-in Customer',
        deliveryDate: DateTime.tryParse(body['deliveryDate']?.toString() ?? '') ?? DateTime.now(),
        shippingAddress: body['shippingAddress']?.toString() ?? cust?.address,
        driverName: body['driverName']?.toString(),
        vehicleNumber: body['vehicleNumber']?.toString(),
        notes: body['notes']?.toString(),
        status: 'PENDING',
        items: items,
      );
      deliveryNotes.insert(0, dn);
      await LocalRepository.saveDeliveryNotes([dn], companyId);
      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'DELIVERY_NOTE',
        action: 'CREATE',
        entityId: dnId,
        payload: body,
      );
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Delivery Note $dnNum saved locally.', deliveryNote: dn);
    }

    try {
      final res = await apiClient.postJson('/api/v1/delivery-notes', body);
      await loadInvoicingAndCustomers();
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      final raw = res['deliveryNote'] is Map ? res['deliveryNote'] as Map<String, dynamic> : null;
      final dn = raw != null ? DeliveryNoteModel.fromJson(raw) : null;
      return (
        success: true,
        message: 'Delivery Note ${dn?.dnNumber ?? ''} generated (non-posting, zero prices).',
        deliveryNote: dn,
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message, deliveryNote: null);
    }
  }

  Future<({bool success, String message})> updateDeliveryNoteStatus(
    String id,
    String status, {
    String? receivedByName,
  }) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = deliveryNotes.indexWhere((d) => d.id == id);
      if (idx >= 0) {
        final old = deliveryNotes[idx];
        final updated = DeliveryNoteModel(
          id: old.id,
          dnNumber: old.dnNumber,
          invoiceId: old.invoiceId,
          invoiceNumber: old.invoiceNumber,
          customerId: old.customerId,
          customerName: old.customerName,
          deliveryDate: old.deliveryDate,
          shippingAddress: old.shippingAddress,
          driverName: old.driverName,
          vehicleNumber: old.vehicleNumber,
          receivedByName: receivedByName?.trim().isNotEmpty == true ? receivedByName!.trim() : old.receivedByName,
          deliveredAt: status.toUpperCase() == 'DELIVERED' ? DateTime.now() : old.deliveredAt,
          notes: old.notes,
          status: status.toUpperCase(),
          items: old.items,
          createdAt: old.createdAt,
        );
        deliveryNotes[idx] = updated;
        await Future.wait([
          LocalRepository.saveDeliveryNotes([updated], companyId),
          OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: companyId,
            entityType: 'DELIVERY_NOTE_STATUS',
            action: 'UPDATE',
            entityId: id,
            payload: {
              'status': status.toUpperCase(),
              if (receivedByName != null && receivedByName.trim().isNotEmpty) 'receivedByName': receivedByName.trim(),
            },
          ),
        ]);
        dataRefreshNotifier.notify(RefreshDomain.invoices);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Delivery Note marked as $status locally.');
      }
    }

    try {
      await apiClient.patchJson('/api/v1/delivery-notes/$id/status', {
        'status': status,
        if (receivedByName != null && receivedByName.trim().isNotEmpty) 'receivedByName': receivedByName.trim(),
      });
      await loadInvoicingAndCustomers();
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      return (success: true, message: 'Delivery Note marked as $status.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  // =========================================================================
  // PHASE 5: BANK RECONCILIATION ENGINE
  // =========================================================================

  ({BankReconciliationModel? reconciliation, List<UnmatchedBookLineModel> unmatchedBookLines})
      _parseReconciliationDetailPayload(Map<String, dynamic> res) {
    final recRaw = res['reconciliation'] is Map ? res['reconciliation'] as Map<String, dynamic> : null;
    final rec = recRaw != null ? BankReconciliationModel.fromJson(recRaw) : null;
    final bookRaw = res['unmatchedBookLines'] is List
        ? (res['unmatchedBookLines'] as List)
            .whereType<Map<String, dynamic>>()
            .map(UnmatchedBookLineModel.fromJson)
            .toList()
        : <UnmatchedBookLineModel>[];
    return (reconciliation: rec, unmatchedBookLines: bookRaw);
  }

  List<BankReconciliationLineModel> _parseLocalStatementLines(Map<String, dynamic> body) {
    final parsed = <BankReconciliationLineModel>[];
    final explicitLines = body['lines'];
    if (explicitLines is List && explicitLines.isNotEmpty) {
      for (final raw in explicitLines.whereType<Map<String, dynamic>>()) {
        final amt = _roundBhd((raw['amount'] as num?)?.toDouble() ?? 0.0);
        if (amt == 0.0) continue;
        parsed.add(BankReconciliationLineModel(
          id: raw['id']?.toString().isNotEmpty == true ? raw['id'].toString() : _nextOutboxUuid(),
          transactionDate: DateTime.tryParse(raw['transactionDate']?.toString() ?? '') ?? DateTime.now(),
          reference: raw['reference']?.toString(),
          description: raw['description']?.toString() ?? 'Statement Transaction',
          amount: amt,
          isMatched: false,
        ));
      }
      return parsed;
    }

    final rawText = body['rawStatement']?.toString() ?? '';
    if (rawText.trim().isEmpty) return parsed;
    final canonical = BahrainBankPresetHelper.normalizeStatementToCanonicalCsv(rawText);
    final rows = BahrainBankPresetHelper.parseCsvRows(canonical);
    for (int i = 1; i < rows.length; i++) {
      final r = rows[i];
      if (r.isEmpty) continue;
      final dateStr = r.isNotEmpty ? BahrainBankPresetHelper.normalizeDate(r[0]) : '';
      final ref = r.length > 1 && r[1].isNotEmpty ? r[1] : null;
      final desc = r.length > 2 && r[2].isNotEmpty ? r[2] : (ref ?? 'Bank statement line');
      final amt = r.length > 3 ? _roundBhd(BahrainBankPresetHelper.parseBhdNumber(r[3])) : 0.0;
      if (amt == 0.0) continue;
      parsed.add(BankReconciliationLineModel(
        id: _nextOutboxUuid(),
        transactionDate: DateTime.tryParse(dateStr) ?? DateTime.now(),
        reference: ref,
        description: desc,
        amount: amt,
        isMatched: false,
      ));
    }
    return parsed;
  }

  List<UnmatchedBookLineModel> _buildUnmatchedBookLinesLocal(BankReconciliationModel rec) {
    final matchedJlIds = rec.lines.map((l) => l.journalLineId).whereType<String>().toSet();
    final out = <UnmatchedBookLineModel>[];
    for (final je in journalEntries) {
      if (je.status.toUpperCase() == 'REVERSED') continue;
      for (int idx = 0; idx < je.lines.length; idx++) {
        final jl = je.lines[idx];
        if (jl.accountCode != rec.bankAccountCode) continue;
        final syntheticId = '${je.id}#$idx';
        if (matchedJlIds.contains(syntheticId)) continue;
        final signed = _roundBhd(jl.debit - jl.credit);
        if (signed == 0.0) continue;
        out.add(UnmatchedBookLineModel(
          id: syntheticId,
          journalEntryId: je.id,
          entryNumber: je.referenceNumber,
          transactionDate: je.date,
          description: jl.description.isNotEmpty ? jl.description : je.description,
          referenceType: je.sourceTransaction,
          debit: jl.debit,
          credit: jl.credit,
          signedAmount: signed,
        ));
      }
    }
    return out;
  }

  BankReconciliationModel _recalculateLocalReconciliation(BankReconciliationModel rec) {
    final acc = chartOfAccounts.where((a) => a.code == rec.bankAccountCode).firstOrNull;
    final ledgerBal = _roundBhd(acc?.currentBalance ?? rec.ledgerBalance);
    final clearedBal = _roundBhd(
      rec.lines.where((l) => l.isMatched).fold(0.0, (s, l) => s + l.amount),
    );
    final diff = _roundBhd(rec.statementBalance - ledgerBal);
    final matchedCnt = rec.lines.where((l) => l.isMatched).length;
    return BankReconciliationModel(
      id: rec.id,
      reconciliationNumber: rec.reconciliationNumber,
      bankAccountId: rec.bankAccountId,
      bankAccountCode: rec.bankAccountCode,
      bankAccountName: rec.bankAccountName,
      statementDate: rec.statementDate,
      statementBalance: rec.statementBalance,
      ledgerBalance: ledgerBal,
      clearedBalance: clearedBal,
      difference: diff,
      notes: rec.notes,
      status: rec.status,
      totalLines: rec.lines.length,
      matchedLines: matchedCnt,
      unmatchedLines: (rec.lines.length - matchedCnt).clamp(0, rec.lines.length),
      lines: rec.lines,
      createdAt: rec.createdAt,
    );
  }

  Future<
      ({
        bool success,
        String message,
        BankReconciliationModel? reconciliation,
        List<UnmatchedBookLineModel> unmatchedBookLines,
      })> getBankReconciliationDetail(String id) async {
    final localRec = bankReconciliations.where((r) => r.id == id).firstOrNull;
    if (localRec != null && !apiClient.hasToken) {
      return (
        success: true,
        message: 'Loaded locally',
        reconciliation: localRec,
        unmatchedBookLines: _buildUnmatchedBookLinesLocal(localRec),
      );
    }
    try {
      final res = await apiClient.getJson('/api/v1/reconciliations/$id');
      final parsed = _parseReconciliationDetailPayload(res);
      return (
        success: true,
        message: 'Loaded',
        reconciliation: parsed.reconciliation,
        unmatchedBookLines: parsed.unmatchedBookLines,
      );
    } on ApiException catch (e) {
      if (localRec != null) {
        return (
          success: true,
          message: 'Loaded offline cache',
          reconciliation: localRec,
          unmatchedBookLines: _buildUnmatchedBookLinesLocal(localRec),
        );
      }
      return (
        success: false,
        message: e.message,
        reconciliation: null,
        unmatchedBookLines: const <UnmatchedBookLineModel>[],
      );
    }
  }

  Future<
      ({
        bool success,
        String message,
        BankReconciliationModel? reconciliation,
        List<UnmatchedBookLineModel> unmatchedBookLines,
      })> createBankReconciliation(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final recId = _nextOutboxUuid();
      final accId = body['bankAccountId']?.toString();
      final acc = (accId != null && accId.isNotEmpty)
          ? chartOfAccounts.where((a) => a.id == accId).firstOrNull
          : chartOfAccounts.where((a) => a.code == '1020').firstOrNull;
      final parsedLines = _parseLocalStatementLines(body);
      final stmtBal = _roundBhd((body['statementBalance'] as num?)?.toDouble() ?? 0.0);
      final recNum = 'BR-LOC-${(bankReconciliations.length + 1).toString().padLeft(4, '0')}';

      final initialRec = BankReconciliationModel(
        id: recId,
        reconciliationNumber: recNum,
        bankAccountId: acc?.id ?? accId ?? '',
        bankAccountCode: acc?.code ?? '1020',
        bankAccountName: acc?.name ?? 'Bank',
        statementDate: DateTime.tryParse(body['statementDate']?.toString() ?? '') ?? DateTime.now(),
        statementBalance: stmtBal,
        ledgerBalance: acc?.currentBalance ?? 0.0,
        clearedBalance: 0.0,
        difference: _roundBhd(stmtBal - (acc?.currentBalance ?? 0.0)),
        notes: body['notes']?.toString(),
        status: 'IN_PROGRESS',
        lines: parsedLines,
      );

      final structuredPayload = Map<String, dynamic>.from(body)
        ..remove('rawStatement')
        ..['lines'] = parsedLines
            .map((l) => {
                  'id': l.id,
                  'transactionDate': l.transactionDate.toIso8601String(),
                  if (l.reference != null) 'reference': l.reference,
                  if (l.description != null) 'description': l.description,
                  'amount': l.amount,
                })
            .toList();

      final recomputed = _recalculateLocalReconciliation(initialRec);
      bankReconciliations.insert(0, recomputed);
      await Future.wait([
        LocalRepository.saveBankReconciliations([recomputed], companyId),
        OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'BANK_RECONCILIATION',
          action: 'CREATE',
          entityId: recId,
          payload: structuredPayload,
        ),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (
        success: true,
        message: 'Reconciliation $recNum saved locally.',
        reconciliation: recomputed,
        unmatchedBookLines: _buildUnmatchedBookLinesLocal(recomputed),
      );
    }

    try {
      final res = await apiClient.postJson('/api/v1/reconciliations', body);
      final parsed = _parseReconciliationDetailPayload(res);
      await loadAccounting();
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (
        success: true,
        message: 'Reconciliation ${parsed.reconciliation?.reconciliationNumber ?? ''} created.',
        reconciliation: parsed.reconciliation,
        unmatchedBookLines: parsed.unmatchedBookLines,
      );
    } on ApiException catch (e) {
      return (
        success: false,
        message: e.message,
        reconciliation: null,
        unmatchedBookLines: const <UnmatchedBookLineModel>[],
      );
    }
  }

  Future<
      ({
        bool success,
        String message,
        BankReconciliationModel? reconciliation,
        List<UnmatchedBookLineModel> unmatchedBookLines,
      })> importBankStatement(String id, Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = bankReconciliations.indexWhere((r) => r.id == id);
      if (idx >= 0) {
        final old = bankReconciliations[idx];
        final newLines = _parseLocalStatementLines(body);
        final merged = BankReconciliationModel(
          id: old.id,
          reconciliationNumber: old.reconciliationNumber,
          bankAccountId: old.bankAccountId,
          bankAccountCode: old.bankAccountCode,
          bankAccountName: old.bankAccountName,
          statementDate: old.statementDate,
          statementBalance: old.statementBalance,
          ledgerBalance: old.ledgerBalance,
          clearedBalance: old.clearedBalance,
          difference: old.difference,
          notes: old.notes,
          status: old.status,
          lines: [...old.lines, ...newLines],
          createdAt: old.createdAt,
        );
        final recomputed = _recalculateLocalReconciliation(merged);
        bankReconciliations[idx] = recomputed;
        final structuredPayload = Map<String, dynamic>.from(body)
          ..remove('rawStatement')
          ..['lines'] = newLines
              .map((l) => {
                    'id': l.id,
                    'transactionDate': l.transactionDate.toIso8601String(),
                    if (l.reference != null) 'reference': l.reference,
                    if (l.description != null) 'description': l.description,
                    'amount': l.amount,
                  })
              .toList();
        await Future.wait([
          LocalRepository.saveBankReconciliations([recomputed], companyId),
          OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: companyId,
            entityType: 'BANK_RECONCILIATION_IMPORT',
            action: 'UPDATE',
            entityId: id,
            payload: structuredPayload,
          ),
        ]);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (
          success: true,
          message: 'Imported ${newLines.length} statement line(s) locally.',
          reconciliation: recomputed,
          unmatchedBookLines: _buildUnmatchedBookLinesLocal(recomputed),
        );
      }
    }

    try {
      final res = await apiClient.postJson('/api/v1/reconciliations/$id/import', body);
      final parsed = _parseReconciliationDetailPayload(res);
      await loadAccounting();
      return (
        success: true,
        message: 'Statement lines imported.',
        reconciliation: parsed.reconciliation,
        unmatchedBookLines: parsed.unmatchedBookLines,
      );
    } on ApiException catch (e) {
      return (
        success: false,
        message: e.message,
        reconciliation: null,
        unmatchedBookLines: const <UnmatchedBookLineModel>[],
      );
    }
  }

  Future<
      ({
        bool success,
        String message,
        BankReconciliationModel? reconciliation,
        List<UnmatchedBookLineModel> unmatchedBookLines,
      })> autoMatchReconciliation(String id) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = bankReconciliations.indexWhere((r) => r.id == id);
      if (idx >= 0) {
        final old = bankReconciliations[idx];
        final availableBook = _buildUnmatchedBookLinesLocal(old);
        final usedBookIds = <String>{};
        int matches = 0;
        final updatedLines = old.lines.map((l) {
          if (l.isMatched) return l;
          final hit = availableBook
              .where((b) => !usedBookIds.contains(b.id) && (b.signedAmount - l.amount).abs() <= 0.001)
              .firstOrNull;
          if (hit == null) return l;
          usedBookIds.add(hit.id);
          matches++;
          return BankReconciliationLineModel(
            id: l.id,
            journalLineId: hit.id,
            matchedEntryNumber: hit.entryNumber,
            transactionDate: l.transactionDate,
            reference: l.reference,
            description: l.description,
            amount: l.amount,
            isMatched: true,
          );
        }).toList();
        final recomputed = _recalculateLocalReconciliation(BankReconciliationModel(
          id: old.id,
          reconciliationNumber: old.reconciliationNumber,
          bankAccountId: old.bankAccountId,
          bankAccountCode: old.bankAccountCode,
          bankAccountName: old.bankAccountName,
          statementDate: old.statementDate,
          statementBalance: old.statementBalance,
          ledgerBalance: old.ledgerBalance,
          clearedBalance: old.clearedBalance,
          difference: old.difference,
          notes: old.notes,
          status: old.status,
          lines: updatedLines,
          createdAt: old.createdAt,
        ));
        bankReconciliations[idx] = recomputed;
        await LocalRepository.saveBankReconciliations([recomputed], companyId);
        notifyListeners();
        return (
          success: true,
          message: matches > 0 ? 'Auto-matched $matches line(s) locally.' : 'No exact local matches found.',
          reconciliation: recomputed,
          unmatchedBookLines: _buildUnmatchedBookLinesLocal(recomputed),
        );
      }
    }

    try {
      final res = await apiClient.postJson('/api/v1/reconciliations/$id/auto-match', {});
      final parsed = _parseReconciliationDetailPayload(res);
      final count = (res['matchedCount'] is num) ? (res['matchedCount'] as num).toInt() : 0;
      await loadAccounting();
      return (
        success: true,
        message: count > 0 ? 'Auto-matched $count transaction(s).' : 'No new exact matches found.',
        reconciliation: parsed.reconciliation,
        unmatchedBookLines: parsed.unmatchedBookLines,
      );
    } on ApiException catch (e) {
      return (
        success: false,
        message: e.message,
        reconciliation: null,
        unmatchedBookLines: const <UnmatchedBookLineModel>[],
      );
    }
  }

  Future<
      ({
        bool success,
        String message,
        BankReconciliationModel? reconciliation,
        List<UnmatchedBookLineModel> unmatchedBookLines,
      })> matchReconciliationLine(String reconciliationId, String lineId, String? journalLineId) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = bankReconciliations.indexWhere((r) => r.id == reconciliationId);
      if (idx >= 0) {
        final old = bankReconciliations[idx];
        final updatedLines = old.lines
            .map((l) => l.id == lineId
                ? BankReconciliationLineModel(
                    id: l.id,
                    journalLineId: journalLineId,
                    matchedEntryNumber: journalLineId != null ? 'GL-MATCH' : null,
                    transactionDate: l.transactionDate,
                    reference: l.reference,
                    description: l.description,
                    amount: l.amount,
                    isMatched: journalLineId != null,
                  )
                : l)
            .toList();
        final recomputed = _recalculateLocalReconciliation(BankReconciliationModel(
          id: old.id,
          reconciliationNumber: old.reconciliationNumber,
          bankAccountId: old.bankAccountId,
          bankAccountCode: old.bankAccountCode,
          bankAccountName: old.bankAccountName,
          statementDate: old.statementDate,
          statementBalance: old.statementBalance,
          ledgerBalance: old.ledgerBalance,
          clearedBalance: old.clearedBalance,
          difference: old.difference,
          notes: old.notes,
          status: old.status,
          lines: updatedLines,
          createdAt: old.createdAt,
        ));
        bankReconciliations[idx] = recomputed;
        await LocalRepository.saveBankReconciliations([recomputed], companyId);
        // Only queue match if journalLineId is a real UUID (local synthetic '#' IDs resolve after Post & Match or server auto-match)
        if (journalLineId == null || !journalLineId.contains('#')) {
          await OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: companyId,
            entityType: 'BANK_RECONCILIATION_MATCH',
            action: 'UPDATE',
            entityId: reconciliationId,
            payload: {'lineId': lineId, 'journalLineId': journalLineId},
          );
          unawaited(syncEngine.refreshPendingCount());
        }
        notifyListeners();
        return (
          success: true,
          message: journalLineId != null ? 'Statement line matched locally.' : 'Statement line unmatched locally.',
          reconciliation: recomputed,
          unmatchedBookLines: _buildUnmatchedBookLinesLocal(recomputed),
        );
      }
    }

    try {
      final res = await apiClient.patchJson(
        '/api/v1/reconciliations/$reconciliationId/lines/$lineId/match',
        {'journalLineId': journalLineId},
      );
      final parsed = _parseReconciliationDetailPayload(res);
      await loadAccounting();
      return (
        success: true,
        message: journalLineId != null ? 'Statement line matched to GL.' : 'Statement line unmatched.',
        reconciliation: parsed.reconciliation,
        unmatchedBookLines: parsed.unmatchedBookLines,
      );
    } on ApiException catch (e) {
      return (
        success: false,
        message: e.message,
        reconciliation: null,
        unmatchedBookLines: const <UnmatchedBookLineModel>[],
      );
    }
  }

  Future<
      ({
        bool success,
        String message,
        BankReconciliationModel? reconciliation,
        List<UnmatchedBookLineModel> unmatchedBookLines,
      })> completeBankReconciliation(String id, {String? notes}) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = bankReconciliations.indexWhere((r) => r.id == id);
      if (idx >= 0) {
        final old = _recalculateLocalReconciliation(bankReconciliations[idx]);
        if (old.difference.abs() > 0.001) {
          return (
            success: false,
            message: 'Reconciliation difference must be BHD 0.000 before locking.',
            reconciliation: old,
            unmatchedBookLines: _buildUnmatchedBookLinesLocal(old),
          );
        }
        final locked = BankReconciliationModel(
          id: old.id,
          reconciliationNumber: old.reconciliationNumber,
          bankAccountId: old.bankAccountId,
          bankAccountCode: old.bankAccountCode,
          bankAccountName: old.bankAccountName,
          statementDate: old.statementDate,
          statementBalance: old.statementBalance,
          ledgerBalance: old.ledgerBalance,
          clearedBalance: old.clearedBalance,
          difference: old.difference,
          notes: notes?.trim().isNotEmpty == true ? notes!.trim() : old.notes,
          status: 'COMPLETED',
          totalLines: old.totalLines,
          matchedLines: old.matchedLines,
          unmatchedLines: old.unmatchedLines,
          lines: old.lines,
          createdAt: old.createdAt,
        );
        bankReconciliations[idx] = locked;
        await Future.wait([
          LocalRepository.saveBankReconciliations([locked], companyId),
          OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: companyId,
            entityType: 'BANK_RECONCILIATION_COMPLETE',
            action: 'UPDATE',
            entityId: id,
            payload: {if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim()},
          ),
        ]);
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (
          success: true,
          message: 'Reconciliation ${locked.reconciliationNumber} completed & locked locally.',
          reconciliation: locked,
          unmatchedBookLines: _buildUnmatchedBookLinesLocal(locked),
        );
      }
    }

    try {
      final res = await apiClient.postJson('/api/v1/reconciliations/$id/complete', {
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      });
      final parsed = _parseReconciliationDetailPayload(res);
      await loadAccounting();
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (
        success: true,
        message: 'Reconciliation ${parsed.reconciliation?.reconciliationNumber ?? ''} completed and locked.',
        reconciliation: parsed.reconciliation,
        unmatchedBookLines: parsed.unmatchedBookLines,
      );
    } on ApiException catch (e) {
      return (
        success: false,
        message: e.message,
        reconciliation: null,
        unmatchedBookLines: const <UnmatchedBookLineModel>[],
      );
    }
  }

  Future<({bool success, String message})> deleteBankReconciliation(String id) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      bankReconciliations.removeWhere((r) => r.id == id);
      await Future.wait([
        LocalRepository.deleteBankReconciliation(id, companyId),
        OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'BANK_RECONCILIATION',
          action: 'DELETE',
          entityId: id,
          payload: {},
        ),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Draft reconciliation deleted locally.');
    }

    try {
      await apiClient.deleteJson('/api/v1/reconciliations/$id');
      await loadAccounting();
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Draft reconciliation deleted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  /// Resolves the 6xxx GL expense account code for an expense category.
  String _resolveExpenseDebitAccountCode(String? categoryId, String categoryName) {
    final catModel = (categoryId != null && categoryId.isNotEmpty)
        ? expenseCategories.cast<ExpenseCategoryModel?>().firstWhere(
              (c) => c?.id == categoryId,
              orElse: () => null,
            )
        : expenseCategories.cast<ExpenseCategoryModel?>().firstWhere(
              (c) => c != null && c.name.trim().toLowerCase() == categoryName.trim().toLowerCase(),
              orElse: () => null,
            );

    var debitCode = catModel?.defaultAccountCode ?? '';
    if (debitCode.isEmpty && catModel?.defaultAccountId != null) {
      debitCode = chartOfAccounts
              .cast<AccountModel?>()
              .firstWhere((a) => a?.id == catModel!.defaultAccountId, orElse: () => null)
              ?.code ??
          '';
    }
    final resolvedName = catModel?.name ?? categoryName;
    if (debitCode.isEmpty) {
      final byName = chartOfAccounts
          .cast<AccountModel?>()
          .firstWhere(
            (a) => a != null && a.name.trim().toLowerCase() == resolvedName.trim().toLowerCase(),
            orElse: () => null,
          );
      debitCode = byName?.code ?? '';
    }
    if (debitCode.isEmpty) {
      final lower = resolvedName.toLowerCase();
      if (lower.contains('rent') || lower.contains('lease')) {
        debitCode = '6010';
      } else if (lower.contains('salar') || lower.contains('wage')) {
        debitCode = '6020';
      } else if (lower.contains('electric') || lower.contains('water') || lower.contains('ewa')) {
        debitCode = '6030';
      } else if (lower.contains('internet') || lower.contains('telecom')) {
        debitCode = '6040';
      } else if (lower.contains('market') || lower.contains('advert')) {
        debitCode = '6050';
      } else if (lower.contains('suppl') || lower.contains('office')) {
        debitCode = '6060';
      } else {
        debitCode = '6090';
      }
    }
    return debitCode;
  }

  String _resolveExpenseCreditAccountCode(String paymentMethodOrSource, {bool hasSupplier = false}) {
    final up = paymentMethodOrSource.trim().toUpperCase();
    if (up == 'CREDIT' || up == 'PENDING') return hasSupplier ? '2010' : '2020';
    if (up == 'EMPLOYEE_REIMBURSABLE' || up == 'EMPLOYEE') return '2030';
    if (up == 'SHAREHOLDER_LOAN' || up == 'SHAREHOLDER') return '2040';
    if (up == 'OWNER_CAPITAL' || up == 'OWNER CAPITAL') return '3010';
    if (up == 'CASH') return '1010';
    if (up == 'PETTY_CASH' || up == 'PETTY CASH') return '1030';
    return '1020';
  }

  String _formatExpensePaymentLabel(String paymentMethodOrSource) {
    final up = paymentMethodOrSource.trim().toUpperCase();
    if (up == 'CREDIT' || up == 'PENDING') return 'Credit';
    if (up == 'EMPLOYEE_REIMBURSABLE' || up == 'EMPLOYEE') return 'Employee';
    if (up == 'SHAREHOLDER_LOAN' || up == 'SHAREHOLDER') return 'Shareholder';
    if (up == 'OWNER_CAPITAL' || up == 'OWNER CAPITAL') return 'Owner Capital';
    if (up == 'CASH') return 'Cash';
    if (up == 'PETTY_CASH' || up == 'PETTY CASH') return 'Petty Cash';
    return 'Bank';
  }

  Future<({bool success, String message})> createExpense(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';

    // PATH 1: LOCAL-FIRST ZERO-LAG (< 5ms on SQLite WAL)
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      try {
        final expId = _nextOutboxUuid();
        final amt = (body['amount'] as num?)?.toDouble() ?? 0.0;
        final tax = (body['taxAmount'] as num?)?.toDouble() ?? 0.0;
        final desc = body['description']?.toString() ?? 'Operating Expense';
        final catId = body['categoryId']?.toString() ?? '';
        final catModel = expenseCategories.cast<ExpenseCategoryModel?>().firstWhere(
              (c) => c?.id == catId,
              orElse: () => null,
            );
        final catName = catModel?.name ?? 'General';
        final debitCode = _resolveExpenseDebitAccountCode(catId, catName);
        final methodRaw = (body['paymentMethod']?.toString() ?? 'CASH').toUpperCase();
        final isCredit = methodRaw == 'CREDIT' || (body['status']?.toString().toUpperCase() == 'PENDING');
        final isReimb = methodRaw == 'EMPLOYEE_REIMBURSABLE' || methodRaw == 'SHAREHOLDER_LOAN';
        final supId = body['supplierId']?.toString();
        final supName = (supId != null && supId.isNotEmpty)
            ? suppliers.cast<SupplierModel?>().firstWhere((s) => s?.id == supId, orElse: () => null)?.name
            : null;
        final fundedByUserId = body['fundedByUserId']?.toString();
        final fundedByLabel = body['fundedByLabel']?.toString();
        final payeeName = body['payeeName']?.toString();
        final roundAmt = _roundBhd(amt);
        final roundTax = _roundBhd(tax);
        final roundTot = _roundBhd(roundAmt + roundTax);

        final localExp = ExpenseModel(
          id: expId,
          expenseCode: 'EXP-${DateTime.now().millisecondsSinceEpoch % 100000}',
          category: catName,
          categoryId: catId,
          supplierId: supId,
          supplierName: supName,
          payeeName: payeeName,
          description: desc,
          amount: amt,
          taxAmount: tax,
          paymentSource: _formatExpensePaymentLabel(methodRaw),
          fundingSource: methodRaw,
          fundedByUserId: fundedByUserId,
          fundedByLabel: fundedByLabel,
          reimbursementStatus: isReimb ? 'PENDING' : null,
          date: body['expenseDate'] != null ? DateTime.tryParse(body['expenseDate'].toString()) ?? DateTime.now() : DateTime.now(),
          dueDate: isCredit && body['dueDate'] != null ? DateTime.tryParse(body['dueDate'].toString()) : null,
          paidAmount: isCredit ? 0.0 : roundTot,
          balanceDue: isCredit ? roundTot : 0.0,
          status: isCredit ? 'PENDING' : 'PAID',
          loggedBy: fundedByLabel ?? supName ?? payeeName ?? (authService.currentUser?.fullName ?? 'Cashier'),
        );

        await LocalRepository.saveExpense(localExp, companyId);
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'EXPENSE',
          action: 'CREATE',
          entityId: expId,
          payload: body,
        );

        expenses.insert(0, localExp);
        final creditCode = _resolveExpenseCreditAccountCode(
          methodRaw,
          hasSupplier: supId != null && supId.isNotEmpty,
        );
        if (roundTot > 0) {
          await _applyLocalJournalPosting(
            companyId: companyId,
            description: 'Expense ${localExp.expenseCode}: $desc${supName != null ? " ($supName)" : ""}',
            sourceTransaction: 'EXPENSE',
            date: localExp.date,
            lines: [
              (accountCode: debitCode, debit: roundAmt, credit: 0.0, lineDesc: desc),
              if (roundTax > 0) (accountCode: '2110', debit: roundTax, credit: 0.0, lineDesc: 'VAT input'),
              (
                accountCode: creditCode,
                debit: 0.0,
                credit: roundTot,
                lineDesc: isCredit ? 'Payable to ${supName ?? "Supplier"}' : '${localExp.paymentSource} payment',
              ),
            ],
          );
        }
        notifyListeners();

        unawaited(syncEngine.refreshPendingCount());
        unawaited(syncEngine.syncNow());

        return (
          success: true,
          message: 'Expense saved locally (${localExp.expenseCode}). Syncing to cloud...',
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
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = expenses.indexWhere((e) => e.id == id);
      if (idx >= 0) {
        final cur = expenses[idx];
        final nextCatId = body['categoryId']?.toString() ?? cur.categoryId ?? '';
        final nextCatName = expenseCategories
                .where((c) => c.id == nextCatId)
                .firstOrNull
                ?.name ??
            cur.category;
        final nextAmt = (body['amount'] as num?)?.toDouble() ?? cur.amount;
        final nextTax = (body['taxAmount'] as num?)?.toDouble() ?? cur.taxAmount;
        final nextMethodRaw = body['paymentMethod']?.toString() ?? cur.paymentSource;
        final nextPayLabel = _formatExpensePaymentLabel(nextMethodRaw);
        final nextIsCredit = nextPayLabel.toLowerCase() == 'credit';
        final nextSupId = body.containsKey('supplierId') ? body['supplierId']?.toString() : cur.supplierId;
        final nextSupName = (nextSupId != null && nextSupId.isNotEmpty)
            ? suppliers.cast<SupplierModel?>().firstWhere((s) => s?.id == nextSupId, orElse: () => null)?.name ??
                cur.supplierName
            : null;

        final hasPayments = cur.isCredit && cur.paidAmount > 0.0005;
        if (hasPayments &&
            (_roundBhd(nextAmt) != _roundBhd(cur.amount) ||
                _roundBhd(nextTax) != _roundBhd(cur.taxAmount) ||
                nextPayLabel != cur.paymentSource ||
                nextSupId != cur.supplierId)) {
          return (
            success: false,
            message: 'Cannot change amount, supplier, or payment source after payments are recorded. Void the payment voucher first.',
          );
        }

        final nextTot = _roundBhd(nextAmt + nextTax);
        final updated = ExpenseModel(
          id: cur.id,
          expenseCode: cur.expenseCode,
          category: nextCatName,
          categoryId: nextCatId,
          supplierId: nextSupId,
          supplierName: nextSupName,
          description: body['description']?.toString() ?? cur.description,
          amount: nextAmt,
          taxAmount: nextTax,
          paymentSource: nextPayLabel,
          date: body['expenseDate'] != null ? (DateTime.tryParse(body['expenseDate'].toString()) ?? cur.date) : cur.date,
          dueDate: nextIsCredit
              ? (body.containsKey('dueDate')
                  ? (body['dueDate'] != null ? DateTime.tryParse(body['dueDate'].toString()) : null)
                  : cur.dueDate)
              : null,
          paidAmount: nextIsCredit ? (hasPayments ? cur.paidAmount : 0.0) : nextTot,
          balanceDue: nextIsCredit ? _roundBhd((nextTot - (hasPayments ? cur.paidAmount : 0.0)).clamp(0.0, double.infinity)) : 0.0,
          status: nextIsCredit ? (hasPayments ? cur.status : 'UNPAID') : 'PAID',
          loggedBy: nextSupName ?? cur.loggedBy,
        );
        expenses[idx] = updated;
        await LocalRepository.saveExpense(updated, companyId);

        final oldDebitCode = _resolveExpenseDebitAccountCode(cur.categoryId, cur.category);
        final newDebitCode = _resolveExpenseDebitAccountCode(nextCatId, nextCatName);
        final oldCreditCode = _resolveExpenseCreditAccountCode(
          cur.fundingSource,
          hasSupplier: cur.supplierId != null && cur.supplierId!.isNotEmpty,
        );
        final newCreditCode = _resolveExpenseCreditAccountCode(
          nextMethodRaw,
          hasSupplier: nextSupId != null && nextSupId.isNotEmpty,
        );
        final oldAmt = _roundBhd(cur.amount);
        final oldTax = _roundBhd(cur.taxAmount);
        final oldTot = _roundBhd(oldAmt + oldTax);
        final newAmt = _roundBhd(updated.amount);
        final newTax = _roundBhd(updated.taxAmount);
        final newTot = _roundBhd(newAmt + newTax);

        if (oldDebitCode != newDebitCode ||
            oldCreditCode != newCreditCode ||
            oldAmt != newAmt ||
            oldTax != newTax) {
          final adjLines = <({String accountCode, double debit, double credit, String? lineDesc})>[];
          if (oldTot > 0) {
            adjLines.add((accountCode: oldCreditCode, debit: oldTot, credit: 0.0, lineDesc: 'Reverse ${cur.expenseCode}'));
            if (oldAmt > 0) {
              adjLines.add((accountCode: oldDebitCode, debit: 0.0, credit: oldAmt, lineDesc: 'Reverse ${cur.category}'));
            }
            if (oldTax > 0) {
              adjLines.add((accountCode: '2110', debit: 0.0, credit: oldTax, lineDesc: 'Reverse VAT'));
            }
          }
          if (newTot > 0) {
            adjLines.add((accountCode: newDebitCode, debit: newAmt, credit: 0.0, lineDesc: updated.description));
            if (newTax > 0) {
              adjLines.add((accountCode: '2110', debit: newTax, credit: 0.0, lineDesc: 'VAT input'));
            }
            adjLines.add((accountCode: newCreditCode, debit: 0.0, credit: newTot, lineDesc: '${updated.paymentSource} payment'));
          }
          if (adjLines.length >= 2) {
            await _applyLocalJournalPosting(
              companyId: companyId,
              description: 'Reclassify ${updated.expenseCode}: ${cur.category} -> $nextCatName',
              sourceTransaction: 'EXPENSE_UPDATE',
              date: updated.date,
              lines: adjLines,
            );
          }
        }

        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'EXPENSE_UPDATE',
          action: 'UPDATE',
          entityId: id,
          payload: body,
        );
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        unawaited(syncEngine.syncNow().then((_) => Future.wait([
              loadExpenses(),
              loadAccounting(),
              loadDashboard(),
            ])));
        return (success: true, message: 'Expense and ledger updated.');
      }
    }

    try {
      await apiClient.patchJson('/api/v1/expenses/$id', body);
      unawaited(Future.wait([
        loadExpenses(),
        loadInvoicingAndCustomers(),
        loadAccounting(),
        loadDashboard(),
      ]));
      return (success: true, message: 'Expense and ledger entry updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> deleteExpense(String id) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = expenses.indexWhere((e) => e.id == id);
      if (idx >= 0) {
        final target = expenses[idx];
        if (target.isCredit && target.paidAmount > 0.0005) {
          return (
            success: false,
            message: 'Cannot delete an expense with recorded payments. Void the payment voucher first.',
          );
        }
        final removed = expenses.removeAt(idx);
        await LocalRepository.deleteExpenseById(id, companyId);
        final debitCode = _resolveExpenseDebitAccountCode(removed.categoryId, removed.category);
        final creditCode = _resolveExpenseCreditAccountCode(
          removed.fundingSource,
          hasSupplier: removed.supplierId != null && removed.supplierId!.isNotEmpty,
        );
        final tot = _roundBhd(removed.amount + removed.taxAmount);
        if (tot > 0) {
          await _applyLocalJournalPosting(
            companyId: companyId,
            description: 'Reverse Expense ${removed.expenseCode}',
            sourceTransaction: 'EXPENSE_REVERSAL',
            lines: [
              (accountCode: creditCode, debit: tot, credit: 0.0, lineDesc: 'Refund ${removed.expenseCode}'),
              if (removed.amount > 0) (accountCode: debitCode, debit: 0.0, credit: _roundBhd(removed.amount), lineDesc: 'Reverse expense'),
              if (removed.taxAmount > 0) (accountCode: '2110', debit: 0.0, credit: _roundBhd(removed.taxAmount), lineDesc: 'Reverse VAT'),
            ],
          );
        }
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'EXPENSE_DELETE',
          action: 'DELETE',
          entityId: id,
          payload: {},
        );
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        unawaited(syncEngine.syncNow());
        return (success: true, message: 'Expense deleted & reversed locally.');
      }
    }

    try {
      final res = await apiClient.deleteJson('/api/v1/expenses/$id');
      expenses.removeWhere((e) => e.id == id);
      notifyListeners();
      unawaited(Future.wait([
        loadExpenses(),
        loadInvoicingAndCustomers(),
        loadAccounting(),
        loadDashboard(),
      ]));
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
    final companyId = authService.currentCompany?.id ?? '';
    final cacheKey = 'exp_$expenseId';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final cached = await LocalRepository.loadCachedReceipt(cacheKey, companyId);
      if (cached != null && cached.fileData != null && cached.fileData!.isNotEmpty) {
        return cached;
      }
    }
    final res = await apiClient.getJson('/api/v1/expenses/$expenseId/receipt');
    final rec = res['receipt'] is Map ? res['receipt'] as Map<String, dynamic> : const <String, dynamic>{};
    final fileName = rec['receiptFileName']?.toString();
    final fileData = rec['receiptFileData']?.toString();
    if (LocalDatabase.isInitialized && companyId.isNotEmpty && fileData != null && fileData.isNotEmpty) {
      unawaited(
        LocalRepository.saveCachedReceipt(
          movementId: cacheKey,
          companyId: companyId,
          fileName: fileName ?? 'expense_receipt',
          fileData: fileData,
        ),
      );
    }
    return (fileName: fileName, fileData: fileData);
  }

  Future<({bool success, String message})> payUnpaidExpense(
    String expenseId, {
    required double amount,
    String paymentMethod = 'BANK_TRANSFER',
    String? fundedByUserId,
    String? fundedByLabel,
    String? reference,
    String? notes,
    DateTime? issueDate,
  }) async {
    final companyId = authService.currentCompany?.id ?? '';
    final idx = expenses.indexWhere((e) => e.id == expenseId);
    final roundAmt = _roundBhd(amount);
    if (roundAmt <= 0) {
      return (success: false, message: 'Payment amount must be greater than zero.');
    }
    if (idx >= 0) {
      final exp = expenses[idx];
      if (!exp.isUnpaid) {
        return (success: false, message: 'Only unpaid/pending expenses can be settled.');
      }
      if (roundAmt > _roundBhd(exp.balanceDue) + 0.0005) {
        return (
          success: false,
          message: 'Amount exceeds remaining balance (${exp.balanceDue.toStringAsFixed(3)} BHD).',
        );
      }
    }

    if (LocalDatabase.isInitialized && await OutboxRepository.getPendingCount() > 0) {
      await syncEngine.syncNow();
    }

    try {
      final res = await apiClient.postJson('/api/v1/expenses/$expenseId/payments', {
        'amount': roundAmt,
        'paymentSource': paymentMethod,
        if (fundedByUserId != null && fundedByUserId.isNotEmpty) 'fundedByUserId': fundedByUserId,
        if (fundedByLabel != null && fundedByLabel.isNotEmpty) 'fundedByLabel': fundedByLabel,
        if (issueDate != null) 'paymentDate': issueDate.toUtc().toIso8601String(),
        if (reference != null && reference.trim().isNotEmpty) 'reference': reference.trim(),
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      });

      if (idx >= 0) {
        final cur = expenses[idx];
        final nextPaid = _roundBhd(cur.paidAmount + roundAmt);
        final tot = _roundBhd(cur.amount + cur.taxAmount);
        final nextBal = _roundBhd((tot - nextPaid).clamp(0.0, double.infinity));
        cur.paidAmount = nextPaid;
        cur.balanceDue = nextBal;
        cur.status = nextBal <= 0.0005 ? 'PAID' : 'PARTIALLY_PAID';
        if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
          await LocalRepository.saveExpense(cur, companyId);
        }
        notifyListeners();
      }

      unawaited(Future.wait([
        loadExpenses(),
        loadAccounting(),
        loadParties(),
        loadDashboard(),
      ]));

      final expObj = res['expense'];
      final st = (expObj is Map) ? expObj['status']?.toString() : null;
      return (
        success: true,
        message: st != null ? 'Expense payment recorded ($st).' : 'Expense payment recorded.',
      );
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      // Offline fallback: update local SQLite expense, post local settlement JE, and enqueue EXPENSE_SETTLEMENT
      if (LocalDatabase.isInitialized && companyId.isNotEmpty && idx >= 0) {
        final cur = expenses[idx];
        final nextPaid = _roundBhd(cur.paidAmount + roundAmt);
        final tot = _roundBhd(cur.amount + cur.taxAmount);
        final nextBal = _roundBhd((tot - nextPaid).clamp(0.0, double.infinity));
        cur.paidAmount = nextPaid;
        cur.balanceDue = nextBal;
        cur.status = nextBal <= 0.0005 ? 'PAID' : 'PARTIALLY_PAID';
        await LocalRepository.saveExpense(cur, companyId);
        final liabilityCode = (cur.supplierId != null && cur.supplierId!.isNotEmpty) ? '2010' : '2020';
        final creditCode = _resolveExpenseCreditAccountCode(paymentMethod);
        await _applyLocalJournalPosting(
          companyId: companyId,
          description: 'Settle Expense ${cur.expenseCode}',
          sourceTransaction: 'EXPENSE_SETTLEMENT',
          lines: [
            (accountCode: liabilityCode, debit: roundAmt, credit: 0.0, lineDesc: 'Clear payable ${cur.expenseCode}'),
            (accountCode: creditCode, debit: 0.0, credit: roundAmt, lineDesc: 'Paid via $paymentMethod'),
          ],
        );
        await OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'EXPENSE_SETTLEMENT',
          action: 'CREATE',
          entityId: expenseId,
          payload: {
            'amount': roundAmt,
            'paymentSource': paymentMethod,
            if (fundedByUserId != null && fundedByUserId.isNotEmpty) 'fundedByUserId': fundedByUserId,
            if (fundedByLabel != null && fundedByLabel.isNotEmpty) 'fundedByLabel': fundedByLabel,
            if (issueDate != null) 'paymentDate': issueDate.toUtc().toIso8601String(),
            if (reference != null && reference.trim().isNotEmpty) 'reference': reference.trim(),
            if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
          },
        );
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Expense payment saved offline (${cur.status}). Queued for sync.');
      }
      return (success: false, message: 'Failed to settle expense: $e');
    }
  }

  Future<({bool success, String message})> revertExpensePayment(String expenseId, {String? reason}) async {
    try {
      await apiClient.postJson('/api/v1/expenses/$expenseId/revert-payment', {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      await Future.wait([loadExpenses(), loadAccounting(), loadParties(), loadDashboard()]);
      return (success: true, message: 'Expense payment reverted to Pending.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: 'Failed to revert expense payment: $e');
    }
  }

  Future<Map<String, dynamic>> loadReimbursements({String? liabilityAccountCode}) async {
    final query = liabilityAccountCode != null ? '?liabilityAccountCode=$liabilityAccountCode' : '';
    return apiClient.getJson('/api/v1/expenses/reimbursements$query');
  }

  Future<({bool success, String message})> settleReimbursements({
    required String liabilityAccountCode,
    required String disbursementSource,
    required List<Map<String, dynamic>> items,
    String? notes,
  }) async {
    try {
      final res = await apiClient.postJson('/api/v1/expenses/reimbursements/settle', {
        'liabilityAccountCode': liabilityAccountCode,
        'disbursementSource': disbursementSource,
        'items': items,
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      });
      unawaited(Future.wait([loadExpenses(), loadPurchases(), loadAccounting(), loadDashboard()]));
      final tot = (res['totalReimbursed'] as num?)?.toStringAsFixed(3) ?? '0.000';
      return (success: true, message: 'Reimbursed $tot BHD cleanly.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    } catch (e) {
      return (success: false, message: 'Failed to settle reimbursement: $e');
    }
  }

  Future<({bool success, String message})> createExpenseCategory(String name) async {
    final companyId = authService.currentCompany?.id ?? '';
    final trimmed = name.trim();
    if (trimmed.length < 2) {
      return (success: false, message: 'Category name must be at least 2 characters.');
    }
    if (expenseCategories.any((c) => c.name.trim().toLowerCase() == trimmed.toLowerCase())) {
      return (success: false, message: 'Expense category "$trimmed" already exists.');
    }
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final usedCodes = chartOfAccounts.map((a) => a.code).toSet();
      var nextCode = 6100;
      while (usedCodes.contains(nextCode.toString()) && nextCode < 6999) {
        nextCode += 10;
      }
      final localAcc = AccountModel(
        id: _nextOutboxUuid(),
        code: nextCode.toString(),
        name: trimmed,
        category: 'Expense',
        normalBalance: 'DEBIT',
        currentBalance: 0.0,
        isSystem: false,
        isActive: true,
      );
      chartOfAccounts.removeWhere((a) => a.code == localAcc.code);
      chartOfAccounts.add(localAcc);
      chartOfAccounts.sort((a, b) => a.code.compareTo(b.code));
      await LocalRepository.saveAccounts([localAcc], companyId);

      final cat = ExpenseCategoryModel(
        id: _nextOutboxUuid(),
        name: trimmed,
        defaultAccountId: localAcc.id,
        defaultAccountCode: localAcc.code,
        defaultAccountName: localAcc.name,
      );
      expenseCategories.add(cat);
      expenseCategories.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      await LocalRepository.saveExpenseCategories([cat], companyId);
      await OutboxRepository.enqueue(
        id: _nextOutboxUuid(),
        companyId: companyId,
        entityType: 'EXPENSE_CATEGORY',
        action: 'CREATE',
        entityId: cat.id,
        payload: {'name': trimmed},
      );
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      unawaited(syncEngine.syncNow());
      return (success: true, message: 'Category "$trimmed" & ledger (${localAcc.code}) created.');
    }

    try {
      await apiClient.postJson('/api/v1/expenses/categories', {'name': trimmed});
      await Future.wait([loadExpenses(), loadAccounting()]);
      return (success: true, message: 'Category "$trimmed" & dedicated ledger created.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> createRecurringExpense(Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final recId = _nextOutboxUuid();
      final catId = body['categoryId']?.toString() ?? '';
      final catName = expenseCategories.where((c) => c.id == catId).firstOrNull?.name ?? 'Operating';
      final rec = RecurringExpenseModel(
        id: recId,
        title: body['title']?.toString() ?? 'Recurring Expense',
        category: catName,
        description: body['description']?.toString() ?? '',
        amount: (body['amount'] as num?)?.toDouble() ?? 0.0,
        paymentSource: (body['paymentSource'] ?? 'BANK').toString().toUpperCase() == 'CASH' ? 'Cash' : 'Bank',
        frequency: (body['frequency'] ?? 'MONTHLY').toString().toUpperCase(),
        lastExpenseDate: DateTime.now(),
        nextExpenseDate: DateTime.tryParse(body['nextExpenseDate']?.toString() ?? '') ?? DateTime.now(),
        status: 'Active',
      );
      recurringExpenses.insert(0, rec);
      await Future.wait([
        LocalRepository.saveRecurringExpenses([rec], companyId),
        OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: companyId,
          entityType: 'RECURRING_EXPENSE',
          action: 'CREATE',
          entityId: recId,
          payload: body,
        ),
      ]);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Recurring schedule saved locally.');
    }

    try {
      await apiClient.postJson('/api/v1/expenses/recurring', body);
      await loadExpenses();
      return (success: true, message: 'Recurring schedule saved.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateRecurringExpense(String id, Map<String, dynamic> body) async {
    final companyId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && companyId.isNotEmpty) {
      final idx = recurringExpenses.indexWhere((r) => r.id == id);
      if (idx >= 0) {
        final cur = recurringExpenses[idx];
        final rawStatus = (body['status']?.toString() ?? cur.status).toUpperCase();
        final nextStatus = rawStatus == 'PAUSED'
            ? 'Paused'
            : (rawStatus == 'CANCELLED' ? 'Cancelled' : 'Active');
        final updated = RecurringExpenseModel(
          id: cur.id,
          title: body['title']?.toString() ?? cur.title,
          category: cur.category,
          description: body['description']?.toString() ?? cur.description,
          amount: (body['amount'] as num?)?.toDouble() ?? cur.amount,
          paymentSource: body['paymentSource'] != null
              ? (body['paymentSource'].toString().toUpperCase() == 'CASH' ? 'Cash' : 'Bank')
              : cur.paymentSource,
          frequency: body['frequency']?.toString().toUpperCase() ?? cur.frequency,
          lastExpenseDate: cur.lastExpenseDate,
          nextExpenseDate: body['nextExpenseDate'] != null
              ? (DateTime.tryParse(body['nextExpenseDate'].toString()) ?? cur.nextExpenseDate)
              : cur.nextExpenseDate,
          status: nextStatus,
        );
        recurringExpenses[idx] = updated;
        await Future.wait([
          LocalRepository.saveRecurringExpenses([updated], companyId),
          OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: companyId,
            entityType: 'RECURRING_EXPENSE_UPDATE',
            action: 'UPDATE',
            entityId: id,
            payload: body,
          ),
        ]);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Recurring expense updated locally.');
      }
    }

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

  // =========================================================================
  // MONTH-1 ONBOARDING, MESSY CATEGORY RULES & BANK-FEED POST & MATCH
  // =========================================================================

  /// Finds the best matching Merchant Keyword Rule for a bank description or memo.
  CategorizationRuleModel? suggestRuleForDescription(String description) {
    final lower = description.trim().toLowerCase();
    if (lower.isEmpty) return null;
    for (final rule in categorizationRules) {
      final kw = rule.keyword.trim().toLowerCase();
      if (kw.isNotEmpty && lower.contains(kw)) {
        return rule;
      }
    }
    return null;
  }

  /// Refreshes saved Merchant Keyword Rules and Month-1 Import Batches from backend + persists to SQLite.
  Future<void> loadOnboardingMetadata() async {
    final compId = authService.currentCompany?.id ?? '';
    if (compId.isEmpty) return;
    try {
      final results = await Future.wait([
        apiClient.getJson('/api/v1/onboarding/rules'),
        apiClient.getJson('/api/v1/onboarding/batches'),
      ]);
      final rawRules = (results[0]['rules'] as List?) ?? [];
      categorizationRules = rawRules.whereType<Map<String, dynamic>>().map((r) {
        final code = r['accountCode']?.toString() ?? '6090';
        final acc = chartOfAccounts.where((a) => a.code == code).firstOrNull;
        return CategorizationRuleModel(
          id: r['id']?.toString() ?? _nextOutboxUuid(),
          keyword: r['keyword']?.toString() ?? '',
          accountCode: code,
          accountName: acc?.name ?? r['categoryName']?.toString() ?? 'Other Expenses',
          categoryName: r['categoryName']?.toString() ?? 'Operating Expense',
          vatRate: r['defaultHasVat'] == true ? 0.10 : 0.0,
          createdAt: DateTime.tryParse(r['createdAt']?.toString() ?? ''),
        );
      }).toList();

      final rawBatches = (results[1]['batches'] as List?) ?? [];
      importBatches = rawBatches.whereType<Map<String, dynamic>>().map((b) {
        final createdIdsMap = b['createdIds'] is Map ? b['createdIds'] as Map : const {};
        final flatIds = <String>[
          for (final entry in createdIdsMap.values)
            if (entry is List) ...entry.map((e) => e.toString()),
        ];
        return ImportBatchModel(
          id: b['batchId']?.toString() ?? b['id']?.toString() ?? _nextOutboxUuid(),
          batchType: b['batchType']?.toString() ?? 'TRIAL_BALANCE',
          cutOffDate: b['cutOffDate']?.toString() ?? '',
          summary: b['summary']?.toString() ?? '',
          status: b['rolledBack'] == true ? 'ROLLED_BACK' : 'COMMITTED',
          createdIds: flatIds,
          createdAt: DateTime.tryParse(b['createdAt']?.toString() ?? ''),
        );
      }).toList();

      await Future.wait([
        LocalRepository.saveCategorizationRules(categorizationRules, compId),
        LocalRepository.saveImportBatches(importBatches, compId),
      ]);
      notifyListeners();
    } catch (_) {
      // Offline mode keeps locally hydrated rules & batches intact
    }
  }

  Future<({bool success, String message})> saveCategorizationRule({
    required String keyword,
    required String categoryName,
    required String accountCode,
    bool defaultHasVat = false,
    String paymentMethod = 'BANK_TRANSFER',
  }) async {
    final compId = authService.currentCompany?.id ?? '';
    final acc = chartOfAccounts.where((a) => a.code == accountCode).firstOrNull;
    final payload = {
      'keyword': keyword.trim(),
      'categoryName': categoryName.trim(),
      'accountCode': accountCode.trim(),
      'defaultHasVat': defaultHasVat,
      'paymentMethod': paymentMethod,
    };

    if (LocalDatabase.isInitialized && compId.isNotEmpty) {
      final ruleId = _nextOutboxUuid();
      final localRule = CategorizationRuleModel(
        id: ruleId,
        keyword: keyword.trim(),
        accountCode: accountCode.trim(),
        accountName: acc?.name ?? categoryName.trim(),
        categoryName: categoryName.trim(),
        vatRate: defaultHasVat ? 0.10 : 0.0,
        createdAt: DateTime.now(),
      );
      categorizationRules = [
        localRule,
        ...categorizationRules.where((r) => r.keyword.toLowerCase() != localRule.keyword.toLowerCase()),
      ];
      await Future.wait([
        LocalRepository.saveCategorizationRules(categorizationRules, compId),
        OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: compId,
          entityType: 'CATEGORIZATION_RULE',
          action: 'CREATE',
          entityId: ruleId,
          payload: payload,
        ),
      ]);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Rule "${localRule.keyword}" -> ${localRule.categoryName} saved locally.');
    }

    try {
      final res = await apiClient.postJson('/api/v1/onboarding/rules', payload);
      final rule = CategorizationRuleModel(
        id: res['id']?.toString() ?? _nextOutboxUuid(),
        keyword: res['keyword']?.toString() ?? keyword.trim(),
        accountCode: res['accountCode']?.toString() ?? accountCode.trim(),
        accountName: acc?.name ?? categoryName.trim(),
        categoryName: res['categoryName']?.toString() ?? categoryName.trim(),
        vatRate: defaultHasVat ? 0.10 : 0.0,
        createdAt: DateTime.now(),
      );
      categorizationRules = [
        rule,
        ...categorizationRules.where((r) => r.keyword.toLowerCase() != rule.keyword.toLowerCase()),
      ];
      notifyListeners();
      return (success: true, message: 'Rule "${rule.keyword}" -> ${rule.categoryName} saved.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> deleteCategorizationRule(String ruleId) async {
    final compId = authService.currentCompany?.id ?? '';
    categorizationRules = categorizationRules.where((r) => r.id != ruleId).toList();
    if (LocalDatabase.isInitialized && compId.isNotEmpty) {
      await Future.wait([
        LocalRepository.deleteCategorizationRule(ruleId, compId),
        OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: compId,
          entityType: 'CATEGORIZATION_RULE',
          action: 'DELETE',
          entityId: ruleId,
          payload: {},
        ),
      ]);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Keyword rule deleted locally.');
    }

    try {
      await apiClient.deleteJson('/api/v1/onboarding/rules/$ruleId');
    } on ApiException catch (e) {
      if (e.statusCode != 0 && e.statusCode < 500) return (success: false, message: e.message);
    }
    notifyListeners();
    return (success: true, message: 'Keyword rule deleted.');
  }

  Future<({bool success, String message})> importOpeningTrialBalance({
    required String cutOffDate,
    String? description,
    bool plugToOpeningBalanceEquity = true,
    required List<Map<String, dynamic>> lines,
  }) async {
    final compId = authService.currentCompany?.id ?? '';
    final payload = {
      'cutOffDate': cutOffDate,
      if (description != null && description.trim().isNotEmpty) 'description': description.trim(),
      'plugToOpeningBalanceEquity': plugToOpeningBalanceEquity,
      'lines': lines,
    };

    if (LocalDatabase.isInitialized && compId.isNotEmpty) {
      final batchId = _nextOutboxUuid();
      double totDr = 0.0;
      double totCr = 0.0;
      final glLines = <({String accountCode, double debit, double credit, String lineDesc})>[];
      for (final row in lines) {
        final dr = _roundBhd((row['debit'] as num?)?.toDouble() ?? 0.0);
        final cr = _roundBhd((row['credit'] as num?)?.toDouble() ?? 0.0);
        if (dr <= 0 && cr <= 0) continue;
        totDr = _roundBhd(totDr + dr);
        totCr = _roundBhd(totCr + cr);
        glLines.add((
          accountCode: row['accountCode'].toString(),
          debit: dr,
          credit: cr,
          lineDesc: row['memo']?.toString() ?? 'Opening balance ($cutOffDate)',
        ));
      }
      final diff = _roundBhd(totDr - totCr);
      if (diff != 0.0) {
        if (!plugToOpeningBalanceEquity) {
          return (success: false, message: 'Opening Trial Balance is unbalanced by ${diff.toStringAsFixed(3)} BHD.');
        }
        if (!chartOfAccounts.any((a) => a.code == '3090')) {
          final eq = AccountModel(
            code: '3090',
            name: 'Opening Balance Equity',
            category: 'Equity',
            normalBalance: 'Credit',
            currentBalance: 0.0,
          );
          chartOfAccounts.add(eq);
          await LocalRepository.saveAccounts([eq], compId, pruneSeededPlaceholders: false);
        }
        glLines.add((
          accountCode: '3090',
          debit: diff < 0 ? diff.abs() : 0.0,
          credit: diff > 0 ? diff : 0.0,
          lineDesc: 'Opening Balance Equity plug ($cutOffDate)',
        ));
      }

      final postDate = DateTime.tryParse(cutOffDate) ?? DateTime.now();
      await _applyLocalJournalPosting(
        companyId: compId,
        description: description ?? 'Opening Trial Balance as of $cutOffDate',
        sourceTransaction: 'OPENING_BALANCE',
        date: postDate,
        lines: glLines,
      );

      final batch = ImportBatchModel(
        id: batchId,
        batchType: 'TRIAL_BALANCE',
        cutOffDate: cutOffDate,
        summary: 'Opening Trial Balance (${glLines.length} lines, ${_roundBhd(totDr + (diff < 0 ? diff.abs() : 0.0)).toStringAsFixed(3)} BHD)',
        createdIds: [journalEntries.isNotEmpty ? journalEntries.first.id : batchId],
      );
      importBatches.insert(0, batch);
      await Future.wait([
        LocalRepository.saveImportBatches([batch], compId),
        OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: compId,
          entityType: 'ONBOARDING_TRIAL_BALANCE',
          action: 'CREATE',
          entityId: batchId,
          payload: payload,
        ),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Opening Trial Balance saved locally (${lines.length} rows).');
    }

    try {
      await apiClient.postJson('/api/v1/onboarding/trial-balance', payload);
      await Future.wait([loadAccounting(), loadOnboardingMetadata()]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Opening Trial Balance posted (${lines.length} rows).');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> importSubledgers({
    required String cutOffDate,
    bool postAccountingEntry = true,
    required List<Map<String, dynamic>> rows,
  }) async {
    final compId = authService.currentCompany?.id ?? '';
    final payload = {
      'cutOffDate': cutOffDate,
      'postAccountingEntry': postAccountingEntry,
      'rows': rows,
    };

    if (LocalDatabase.isInitialized && compId.isNotEmpty) {
      final batchId = _nextOutboxUuid();
      final cutDate = DateTime.tryParse(cutOffDate) ?? DateTime.now();
      double totAr = 0.0;
      double totAp = 0.0;
      final createdIds = <String>[];

      for (int i = 0; i < rows.length; i++) {
        final r = rows[i];
        final kind = r['kind']?.toString().toUpperCase() ?? 'CUSTOMER';
        final name = r['name']?.toString() ?? 'Party';
        final bal = _roundBhd((r['openingBalance'] as num?)?.toDouble() ?? 0.0);
        if (bal <= 0) continue;

        if (kind == 'CUSTOMER') {
          var cust = customers.where((c) => c.name.toLowerCase() == name.toLowerCase()).firstOrNull;
          if (cust == null) {
            cust = CustomerModel(
              id: _nextOutboxUuid(),
              name: name,
              email: r['email']?.toString() ?? '',
              phone: r['phone']?.toString() ?? '',
              crNumber: '',
              vatNumber: r['vatNumber']?.toString() ?? '',
            );
            customers.add(cust);
            await LocalRepository.saveCustomers([cust], compId);
          }
          final invId = _nextOutboxUuid();
          final inv = InvoiceModel(
            id: invId,
            invoiceNumber: r['referenceNumber']?.toString() ?? 'OPN-INV-${batchId.substring(0, 6).toUpperCase()}-${i + 1}',
            customerId: cust.id,
            customerName: cust.name,
            issueDate: cutDate,
            dueDate: DateTime.tryParse(r['dueDate']?.toString() ?? '') ?? cutDate,
            subtotal: bal,
            taxAmount: 0.0,
            totalAmount: bal,
            paidAmount: 0.0,
            status: 'Issued',
            lines: [InvoiceLineModel(description: 'Opening AR ($cutOffDate)', quantity: 1, unitPrice: bal, vatTreatment: 'zero')],
          );
          invoices.insert(0, inv);
          await LocalRepository.saveInvoices([inv], compId);
          createdIds.add(invId);
          totAr = _roundBhd(totAr + bal);
        } else {
          var sup = suppliers.where((s) => s.name.toLowerCase() == name.toLowerCase()).firstOrNull;
          if (sup == null) {
            sup = SupplierModel(
              id: _nextOutboxUuid(),
              name: name,
              email: r['email']?.toString(),
              phone: r['phone']?.toString(),
            );
            suppliers.add(sup);
            await LocalRepository.saveSuppliers([sup], compId);
          }
          final billId = _nextOutboxUuid();
          final bill = PurchaseBillModel(
            id: billId,
            billNumber: r['referenceNumber']?.toString() ?? 'OPN-BILL-${batchId.substring(0, 6).toUpperCase()}-${i + 1}',
            supplierId: sup.id,
            vendorName: sup.name,
            vendorCompany: sup.name,
            vendorPhone: sup.phone ?? '—',
            vendorEmail: sup.email ?? '—',
            billDate: cutDate,
            dueDate: DateTime.tryParse(r['dueDate']?.toString() ?? '') ?? cutDate,
            subtotal: bal,
            taxAmount: 0.0,
            totalAmount: bal,
            paidAmount: 0.0,
            status: 'Pending',
            paymentSource: 'Credit',
            category: 'Opening Balance',
            items: [PurchaseBillItemModel(description: 'Opening AP ($cutOffDate)', quantity: 1, unitCost: bal, taxRate: 0.0)],
          );
          purchaseBills.insert(0, bill);
          await LocalRepository.savePurchases([bill], compId);
          createdIds.add(billId);
          totAp = _roundBhd(totAp + bal);
        }
      }

      if (postAccountingEntry && (totAr > 0 || totAp > 0)) {
        final eqDiff = _roundBhd(totAr - totAp);
        await _applyLocalJournalPosting(
          companyId: compId,
          description: 'Month-1 Opening AR/AP Subledgers ($cutOffDate)',
          sourceTransaction: 'OPENING_BALANCE',
          date: cutDate,
          lines: [
            if (totAr > 0) (accountCode: '1100', debit: totAr, credit: 0.0, lineDesc: 'Opening AR'),
            if (totAp > 0) (accountCode: '2010', debit: 0.0, credit: totAp, lineDesc: 'Opening AP'),
            if (eqDiff != 0.0)
              (accountCode: '3090', debit: eqDiff < 0 ? eqDiff.abs() : 0.0, credit: eqDiff > 0 ? eqDiff : 0.0, lineDesc: 'Opening Balance Equity'),
          ],
        );
      }

      final batch = ImportBatchModel(
        id: batchId,
        batchType: 'SUBLEDGERS',
        cutOffDate: cutOffDate,
        summary: 'Opening AR (${totAr.toStringAsFixed(3)} BHD) & AP (${totAp.toStringAsFixed(3)} BHD)',
        createdIds: createdIds,
      );
      importBatches.insert(0, batch);
      await Future.wait([
        LocalRepository.saveImportBatches([batch], compId),
        OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: compId,
          entityType: 'ONBOARDING_SUBLEDGERS',
          action: 'CREATE',
          entityId: batchId,
          payload: payload,
        ),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Imported ${rows.length} opening customer/supplier balance(s) locally.');
    }

    try {
      await apiClient.postJson('/api/v1/onboarding/subledgers', payload);
      await Future.wait([loadInvoicingAndCustomers(), loadPurchases(), loadAccounting(), loadOnboardingMetadata()]);
      dataRefreshNotifier.notify(RefreshDomain.invoices);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Imported ${rows.length} opening customer/supplier balance(s).');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> importInventoryBatch({
    required String cutOffDate,
    bool postAccountingEntry = true,
    required List<Map<String, dynamic>> rows,
  }) async {
    final compId = authService.currentCompany?.id ?? '';
    final payload = {
      'cutOffDate': cutOffDate,
      'postAccountingEntry': postAccountingEntry,
      'rows': rows,
    };

    if (LocalDatabase.isInitialized && compId.isNotEmpty) {
      final batchId = _nextOutboxUuid();
      final createdIds = <String>[];
      double totalVal = 0.0;
      final savedProds = <ProductModel>[];

      for (final r in rows) {
        final sku = r['sku']?.toString() ?? '';
        final name = r['name']?.toString() ?? '';
        if (sku.isEmpty || name.isEmpty) continue;
        final qty = ((r['quantity'] as num?)?.toDouble() ?? 0.0).round();
        final cost = _roundBhd((r['purchaseCost'] as num?)?.toDouble() ?? 0.0);
        final sell = _roundBhd((r['sellingPrice'] as num?)?.toDouble() ?? 0.0);
        final existingIdx = products.indexWhere((p) => p.sku.toLowerCase() == sku.toLowerCase());
        final prodId = existingIdx >= 0 ? products[existingIdx].id : _nextOutboxUuid();
        final prod = ProductModel(
          id: prodId,
          name: name,
          sku: sku,
          barcode: r['barcode']?.toString() ?? '',
          category: r['categoryName']?.toString() ?? 'General',
          unit: r['unit']?.toString() ?? 'pcs',
          purchaseCost: cost,
          sellingPrice: sell,
          stockQuantity: qty,
          reorderThreshold: ((r['reorderThreshold'] as num?)?.toDouble() ?? 5.0).round(),
          taxRate: (r['taxRate'] as num?)?.toDouble() ?? 0.10,
        );
        if (existingIdx >= 0) {
          products[existingIdx] = prod;
        } else {
          products.add(prod);
          createdIds.add(prodId);
        }
        savedProds.add(prod);
        totalVal = _roundBhd(totalVal + _roundBhd(qty * cost));
      }

      if (savedProds.isNotEmpty) {
        await LocalRepository.saveProducts(savedProds, compId);
      }
      if (postAccountingEntry && totalVal > 0) {
        await _applyLocalJournalPosting(
          companyId: compId,
          description: 'Month-1 Opening Inventory (${totalVal.toStringAsFixed(3)} BHD)',
          sourceTransaction: 'OPENING_BALANCE',
          date: DateTime.tryParse(cutOffDate) ?? DateTime.now(),
          lines: [
            (accountCode: '1200', debit: totalVal, credit: 0.0, lineDesc: 'Opening inventory valuation'),
            (accountCode: '3090', debit: 0.0, credit: totalVal, lineDesc: 'Opening Balance Equity'),
          ],
        );
      }

      final batch = ImportBatchModel(
        id: batchId,
        batchType: 'INVENTORY',
        cutOffDate: cutOffDate,
        summary: 'Opening Inventory (${rows.length} SKUs, ${totalVal.toStringAsFixed(3)} BHD)',
        createdIds: createdIds,
      );
      importBatches.insert(0, batch);
      await Future.wait([
        LocalRepository.saveImportBatches([batch], compId),
        OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: compId,
          entityType: 'ONBOARDING_INVENTORY',
          action: 'CREATE',
          entityId: batchId,
          payload: payload,
        ),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.inventory);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Imported ${rows.length} opening inventory item(s) locally.');
    }

    try {
      await apiClient.postJson('/api/v1/onboarding/inventory', payload);
      await Future.wait([loadProductsAndInventory(), loadAccounting(), loadOnboardingMetadata()]);
      dataRefreshNotifier.notify(RefreshDomain.inventory);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Imported ${rows.length} opening inventory item(s).');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> importCategorizedExpenses({
    required String cutOffDate,
    required List<Map<String, dynamic>> rows,
  }) async {
    final compId = authService.currentCompany?.id ?? '';
    final payload = {'cutOffDate': cutOffDate, 'rows': rows};

    if (LocalDatabase.isInitialized && compId.isNotEmpty) {
      final batchId = _nextOutboxUuid();
      final createdIds = <String>[];
      double totalBhd = 0.0;

      for (final r in rows) {
        final amt = _roundBhd((r['amount'] as num?)?.toDouble() ?? 0.0);
        final vat = _roundBhd((r['taxAmount'] as num?)?.toDouble() ?? 0.0);
        final tot = _roundBhd(amt + vat);
        final catName = r['targetCategoryName']?.toString() ?? 'Other';
        final accCode = r['accountCode']?.toString() ?? '6090';
        final method = r['paymentMethod']?.toString() ?? 'BANK_TRANSFER';
        final desc = r['description']?.toString() ?? 'Imported Expense';
        final expDate = DateTime.tryParse(r['expenseDate']?.toString() ?? '') ?? DateTime.now();

        final expId = _nextOutboxUuid();
        final exp = ExpenseModel(
          id: expId,
          expenseCode: 'EXP-LOC-${(expenses.length + 1).toString().padLeft(4, '0')}',
          category: catName,
          description: desc,
          amount: amt,
          taxAmount: vat,
          paymentSource: method,
          date: expDate,
          loggedBy: authService.currentUser?.fullName ?? 'Owner',
        );
        expenses.insert(0, exp);
        createdIds.add(expId);
        totalBhd = _roundBhd(totalBhd + tot);

        await LocalRepository.saveExpense(exp, compId);
        await _applyLocalJournalPosting(
          companyId: compId,
          description: 'Imported Expense: $catName - $desc',
          sourceTransaction: 'EXPENSE',
          date: expDate,
          lines: [
            (accountCode: accCode, debit: amt, credit: 0.0, lineDesc: desc),
            if (vat > 0) (accountCode: '2110', debit: vat, credit: 0.0, lineDesc: 'VAT input'),
            (accountCode: method == 'CASH' ? '1010' : '1020', debit: 0.0, credit: tot, lineDesc: method),
          ],
        );

        final kw = r['saveRuleKeyword']?.toString().trim() ?? '';
        if (kw.length >= 2) {
          final rule = CategorizationRuleModel(
            id: _nextOutboxUuid(),
            keyword: kw,
            accountCode: accCode,
            accountName: catName,
            categoryName: catName,
            vatRate: vat > 0 ? 0.10 : 0.0,
          );
          categorizationRules = [
            rule,
            ...categorizationRules.where((existing) => existing.keyword.toLowerCase() != kw.toLowerCase()),
          ];
        }
      }

      if (categorizationRules.isNotEmpty) {
        await LocalRepository.saveCategorizationRules(categorizationRules, compId);
      }

      final batch = ImportBatchModel(
        id: batchId,
        batchType: 'EXPENSES',
        cutOffDate: cutOffDate,
        summary: 'Categorized Expenses (${createdIds.length} rows, ${totalBhd.toStringAsFixed(3)} BHD)',
        createdIds: createdIds,
      );
      importBatches.insert(0, batch);
      await Future.wait([
        LocalRepository.saveImportBatches([batch], compId),
        OutboxRepository.enqueue(
          id: _nextOutboxUuid(),
          companyId: compId,
          entityType: 'ONBOARDING_EXPENSES',
          action: 'CREATE',
          entityId: batchId,
          payload: payload,
        ),
      ]);
      dataRefreshNotifier.notify(RefreshDomain.expenses);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      notifyListeners();
      unawaited(syncEngine.refreshPendingCount());
      return (success: true, message: 'Normalized & saved ${rows.length} expense row(s) locally.');
    }

    try {
      await apiClient.postJson('/api/v1/onboarding/expenses', payload);
      await Future.wait([loadExpenses(), loadAccounting(), loadOnboardingMetadata()]);
      dataRefreshNotifier.notify(RefreshDomain.expenses);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (success: true, message: 'Normalized & posted ${rows.length} expense row(s).');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> rollbackImportBatch(String batchId) async {
    final compId = authService.currentCompany?.id ?? '';
    if (LocalDatabase.isInitialized && compId.isNotEmpty) {
      final idx = importBatches.indexWhere((b) => b.id == batchId);
      if (idx >= 0) {
        final b = importBatches[idx];
        importBatches[idx] = ImportBatchModel(
          id: b.id,
          batchType: b.batchType,
          cutOffDate: b.cutOffDate,
          summary: b.summary,
          status: 'ROLLED_BACK',
          createdIds: b.createdIds,
          createdAt: b.createdAt,
        );
        if (b.batchType == 'EXPENSES' && b.createdIds.isNotEmpty) {
          for (final expId in b.createdIds) {
            expenses.removeWhere((e) => e.id == expId);
            await LocalRepository.deleteExpenseById(expId, compId);
          }
        }
        await Future.wait([
          LocalRepository.saveImportBatches([importBatches[idx]], compId),
          OutboxRepository.enqueue(
            id: _nextOutboxUuid(),
            companyId: compId,
            entityType: 'ONBOARDING_BATCH_ROLLBACK',
            action: 'DELETE',
            entityId: batchId,
            payload: {},
          ),
        ]);
        dataRefreshNotifier.notify(RefreshDomain.accounting);
        notifyListeners();
        unawaited(syncEngine.refreshPendingCount());
        return (success: true, message: 'Import batch marked rolled back locally (syncs reversal).');
      }
    }

    try {
      await apiClient.postJson('/api/v1/onboarding/batches/$batchId/rollback', {});
      await Future.wait([refreshAll(), loadOnboardingMetadata()]);
      return (success: true, message: 'Import batch rolled back cleanly.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<
      ({
        bool success,
        String message,
        BankReconciliationModel? reconciliation,
        List<UnmatchedBookLineModel> unmatchedBookLines,
      })> postBankLineAndMatch({
    required String reconciliationId,
    required String lineId,
    required String accountCode,
    String? categoryName,
    String? description,
    bool hasVat = false,
    bool createExpenseRecord = true,
    String? saveRuleKeyword,
  }) async {
    final compId = authService.currentCompany?.id ?? '';
    final payload = {
      'reconciliationId': reconciliationId,
      'lineId': lineId,
      'accountCode': accountCode,
      if (categoryName != null && categoryName.trim().isNotEmpty) 'categoryName': categoryName.trim(),
      if (description != null && description.trim().isNotEmpty) 'description': description.trim(),
      'hasVat': hasVat,
      'createExpenseRecord': createExpenseRecord,
      if (saveRuleKeyword != null && saveRuleKeyword.trim().length >= 2)
        'saveRuleKeyword': saveRuleKeyword.trim(),
    };

    if (LocalDatabase.isInitialized && compId.isNotEmpty) {
      final recIdx = bankReconciliations.indexWhere((r) => r.id == reconciliationId);
      if (recIdx >= 0) {
        final rec = bankReconciliations[recIdx];
        final line = rec.lines.where((l) => l.id == lineId).firstOrNull;
        if (line != null && !line.isMatched) {
          final absAmt = _roundBhd(line.amount.abs());
          final isOutflow = line.amount < 0;
          final netAmt = hasVat ? _roundBhd(absAmt / 1.1) : absAmt;
          final vatAmt = _roundBhd(absAmt - netAmt);
          final txDesc = (description != null && description.trim().isNotEmpty)
              ? description.trim()
              : (line.description ?? line.reference ?? 'Bank feed transaction');
          final bankCode = rec.bankAccountCode;

          await _applyLocalJournalPosting(
            companyId: compId,
            description: 'Bank Feed Post & Match: $txDesc',
            sourceTransaction: isOutflow ? 'EXPENSE' : 'BANK_FEED',
            date: line.transactionDate,
            lines: isOutflow
                ? [
                    (accountCode: accountCode, debit: netAmt, credit: 0.0, lineDesc: txDesc),
                    if (vatAmt > 0) (accountCode: '2110', debit: vatAmt, credit: 0.0, lineDesc: 'VAT 10%'),
                    (accountCode: bankCode, debit: 0.0, credit: absAmt, lineDesc: 'Bank outflow'),
                  ]
                : [
                    (accountCode: bankCode, debit: absAmt, credit: 0.0, lineDesc: 'Bank inflow'),
                    (accountCode: accountCode, debit: 0.0, credit: netAmt, lineDesc: txDesc),
                    if (vatAmt > 0) (accountCode: '2110', debit: 0.0, credit: vatAmt, lineDesc: 'Output VAT 10%'),
                  ],
          );

          final postedJeNum = journalEntries.isNotEmpty ? journalEntries.first.referenceNumber : 'JE-LOC';
          if (isOutflow && createExpenseRecord) {
            final exp = ExpenseModel(
              id: _nextOutboxUuid(),
              expenseCode: 'EXP-BF-${(expenses.length + 1).toString().padLeft(4, '0')}',
              category: categoryName?.trim().isNotEmpty == true ? categoryName!.trim() : 'Bank Feed Expense',
              description: txDesc,
              amount: netAmt,
              taxAmount: vatAmt,
              paymentSource: 'BANK_TRANSFER',
              date: line.transactionDate,
              loggedBy: authService.currentUser?.fullName ?? 'Owner',
            );
            expenses.insert(0, exp);
            await LocalRepository.saveExpense(exp, compId);
          }

          if (saveRuleKeyword != null && saveRuleKeyword.trim().length >= 2) {
            final kw = saveRuleKeyword.trim();
            final rule = CategorizationRuleModel(
              id: _nextOutboxUuid(),
              keyword: kw,
              accountCode: accountCode,
              accountName: categoryName?.trim() ?? accountCode,
              categoryName: categoryName?.trim() ?? accountCode,
              vatRate: hasVat ? 0.10 : 0.0,
            );
            categorizationRules = [
              rule,
              ...categorizationRules.where((r) => r.keyword.toLowerCase() != kw.toLowerCase()),
            ];
            await LocalRepository.saveCategorizationRules(categorizationRules, compId);
          }

          final updatedLines = rec.lines
              .map((l) => l.id == lineId
                  ? BankReconciliationLineModel(
                      id: l.id,
                      journalLineId: '${journalEntries.first.id}#0',
                      matchedEntryNumber: postedJeNum,
                      transactionDate: l.transactionDate,
                      reference: l.reference,
                      description: l.description,
                      amount: l.amount,
                      isMatched: true,
                    )
                  : l)
              .toList();
          final recomputed = _recalculateLocalReconciliation(BankReconciliationModel(
            id: rec.id,
            reconciliationNumber: rec.reconciliationNumber,
            bankAccountId: rec.bankAccountId,
            bankAccountCode: rec.bankAccountCode,
            bankAccountName: rec.bankAccountName,
            statementDate: rec.statementDate,
            statementBalance: rec.statementBalance,
            ledgerBalance: rec.ledgerBalance,
            clearedBalance: rec.clearedBalance,
            difference: rec.difference,
            notes: rec.notes,
            status: rec.status,
            lines: updatedLines,
            createdAt: rec.createdAt,
          ));
          bankReconciliations[recIdx] = recomputed;
          await Future.wait([
            LocalRepository.saveBankReconciliations([recomputed], compId),
            OutboxRepository.enqueue(
              id: _nextOutboxUuid(),
              companyId: compId,
              entityType: 'BANK_RECONCILIATION_POST_MATCH',
              action: 'CREATE',
              entityId: lineId,
              payload: payload,
            ),
          ]);
          dataRefreshNotifier.notify(RefreshDomain.accounting);
          notifyListeners();
          unawaited(syncEngine.refreshPendingCount());
          return (
            success: true,
            message: 'Posted journal & matched bank line locally.',
            reconciliation: recomputed,
            unmatchedBookLines: _buildUnmatchedBookLinesLocal(recomputed),
          );
        }
      }
    }

    try {
      final res = await apiClient.postJson('/api/v1/onboarding/bank-feed/post-and-match', payload);
      final parsed = _parseReconciliationDetailPayload(res);
      await Future.wait([loadAccounting(), loadExpenses(), loadOnboardingMetadata()]);
      dataRefreshNotifier.notify(RefreshDomain.accounting);
      return (
        success: true,
        message: 'Posted journal entry and matched bank line.',
        reconciliation: parsed.reconciliation,
        unmatchedBookLines: parsed.unmatchedBookLines,
      );
    } on ApiException catch (e) {
      return (
        success: false,
        message: e.message,
        reconciliation: null,
        unmatchedBookLines: const <UnmatchedBookLineModel>[],
      );
    }
  }

  // =========================================================================
  // SHARED PARTIES, SUB-LEDGERS, ACCOUNT GROUPS & AGING REPORTS
  // =========================================================================

  Future<void> loadParties({String role = 'ALL', String? search, bool includeInactive = true}) async {
    isLoadingParties = true;
    notifyListeners();
    try {
      final compId = authService.currentCompany?.id ?? '';
      final res = await _safeFetch(() => apiClient.getJson('/api/v1/parties', query: {
            'role': role,
            'includeInactive': includeInactive.toString(),
            if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
          }));
      if (res?['parties'] is List) {
        final loaded = (res!['parties'] as List)
            .whereType<Map<String, dynamic>>()
            .map(PartyModel.fromJson)
            .toList();
        if (role == 'ALL' && (search == null || search.trim().isEmpty)) {
          parties = loaded;
          if (compId.isNotEmpty) unawaited(LocalRepository.saveParties(parties, compId));
        } else {
          final byId = {for (final p in parties) p.id: p};
          for (final p in loaded) {
            byId[p.id] = p;
          }
          parties = byId.values.toList()..sort((a, b) => a.name.compareTo(b.name));
        }
      }
    } finally {
      isLoadingParties = false;
      notifyListeners();
    }
  }

  Future<List<PartyDuplicateMatchModel>> checkDuplicateParties({
    String? name,
    String? phone,
    String? email,
    String? crNumber,
    String? vatNumber,
    String? excludePartyId,
  }) async {
    final res = await _safeFetch(() => apiClient.postJson('/api/v1/parties/check-duplicates', {
          if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
          if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
          if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
          if (crNumber != null && crNumber.trim().isNotEmpty) 'crNumber': crNumber.trim(),
          if (vatNumber != null && vatNumber.trim().isNotEmpty) 'vatNumber': vatNumber.trim(),
          if (excludePartyId != null && excludePartyId.isNotEmpty) 'excludePartyId': excludePartyId,
        }));
    if (res?['matches'] is List) {
      return (res!['matches'] as List)
          .whereType<Map<String, dynamic>>()
          .map(PartyDuplicateMatchModel.fromJson)
          .toList();
    }
    return const [];
  }

  Future<({bool success, String message, PartyModel? party})> createParty(Map<String, dynamic> body) async {
    try {
      final res = await apiClient.postJson('/api/v1/parties', body);
      final parsed = res['party'] is Map<String, dynamic>
          ? PartyModel.fromJson(res['party'] as Map<String, dynamic>)
          : null;
      await Future.wait([loadParties(), loadInvoicingAndCustomers(), loadPurchases(), loadAccounting()]);
      return (success: true, message: 'Party saved with linked sub-ledgers.', party: parsed);
    } on ApiException catch (e) {
      return (success: false, message: e.message, party: null);
    }
  }

  Future<({bool success, String message, PartyModel? party})> updateParty(
    String partyId,
    Map<String, dynamic> body,
  ) async {
    try {
      final res = await apiClient.patchJson('/api/v1/parties/$partyId', body);
      final parsed = res['party'] is Map<String, dynamic>
          ? PartyModel.fromJson(res['party'] as Map<String, dynamic>)
          : null;
      await Future.wait([loadParties(), loadInvoicingAndCustomers(), loadPurchases(), loadAccounting()]);
      return (success: true, message: 'Party updated successfully.', party: parsed);
    } on ApiException catch (e) {
      return (success: false, message: e.message, party: null);
    }
  }

  Future<({bool success, String message, PartyModel? party})> linkPartyRole(
    String partyId,
    Map<String, dynamic> body,
  ) async {
    try {
      final res = await apiClient.postJson('/api/v1/parties/$partyId/link-role', body);
      final parsed = res['party'] is Map<String, dynamic>
          ? PartyModel.fromJson(res['party'] as Map<String, dynamic>)
          : null;
      await Future.wait([loadParties(), loadInvoicingAndCustomers(), loadPurchases(), loadAccounting()]);
      return (success: true, message: 'Relationship attached to existing Party.', party: parsed);
    } on ApiException catch (e) {
      return (success: false, message: e.message, party: null);
    }
  }

  Future<Map<String, dynamic>?> fetchPartyDetails(String partyId) async {
    return _safeFetch(() => apiClient.getJson('/api/v1/parties/$partyId'));
  }

  Future<Map<String, dynamic>?> fetchPartyStatement(
    String partyId, {
    required String ledgerType,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    return _safeFetch(() => apiClient.getJson('/api/v1/parties/$partyId/statement', query: {
          'ledgerType': ledgerType,
          if (startDate != null) 'startDate': startDate.toIso8601String().split('T').first,
          if (endDate != null) 'endDate': endDate.toIso8601String().split('T').first,
        }));
  }

  /// Builds an instant 0ms local Party Statement from in-memory SQLite-hydrated
  /// `journalEntries` (matching `partyId`, `partyLedgerId`, or `partyName`).
  Map<String, dynamic> buildLocalPartyStatement(
    PartyModel party, {
    required String ledgerType,
    DateTime? startDate,
    DateTime? endDate,
  }) {
    final isCustomer = ledgerType == 'CUSTOMER';
    final controlCode = isCustomer ? '1200' : '2010';
    final ledgerId = isCustomer ? party.customerLedger?.id : party.supplierLedger?.id;
    final partyNameLower = party.name.trim().toLowerCase();

    final startCutoff = startDate == null ? null : DateTime(startDate.year, startDate.month, startDate.day);
    final endCutoff = endDate == null ? null : DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59, 999);

    final sortedEntries = journalEntries
        .where((e) {
          final st = e.status.toUpperCase();
          return st == 'POSTED' || st == 'REVERSED';
        })
        .toList()
      ..sort((a, b) {
        final cmp = a.date.compareTo(b.date);
        return cmp != 0 ? cmp : a.referenceNumber.compareTo(b.referenceNumber);
      });

    double opening = 0.0;
    double totalDebit = 0.0;
    double totalCredit = 0.0;
    final txs = <Map<String, dynamic>>[];

    final docRefs = <String>{
      if (isCustomer && party.customerId != null) ...[
        ...invoices.where((i) => i.customerId == party.customerId).map((i) => i.invoiceNumber),
        ...creditNotes.where((c) => c.customerId == party.customerId).map((c) => c.creditNoteNumber),
        ...receiptVouchers.where((r) => r.customerId == party.customerId).map((r) => r.voucherNumber),
      ],
      if (!isCustomer && party.supplierId != null) ...[
        ...purchaseBills.where((b) => b.supplierId == party.supplierId).map((b) => b.billNumber),
        ...vendorCredits.where((v) => v.supplierId == party.supplierId).map((v) => v.creditNumber),
        ...paymentVouchers.where((p) => p.supplierId == party.supplierId).map((p) => p.voucherNumber),
      ],
    }..removeWhere((s) => s.trim().isEmpty);

    for (final entry in sortedEntries) {
      for (final line in entry.lines) {
        if (line.accountCode != controlCode && (ledgerId == null || line.partyLedgerId != ledgerId)) {
          continue;
        }
        final matchesParty = line.partyId == party.id ||
            (ledgerId != null && line.partyLedgerId == ledgerId) ||
            (line.partyName != null && line.partyName!.trim().toLowerCase() == partyNameLower) ||
            (partyNameLower.isNotEmpty &&
                (entry.description.toLowerCase().contains(partyNameLower) ||
                    line.description.toLowerCase().contains(partyNameLower))) ||
            docRefs.any((ref) => entry.description.contains(ref) || line.description.contains(ref));
        if (!matchesParty) continue;

        final delta = isCustomer ? (line.debit - line.credit) : (line.credit - line.debit);
        if (startCutoff != null && entry.date.isBefore(startCutoff)) {
          opening += delta;
          continue;
        }
        if (endCutoff != null && entry.date.isAfter(endCutoff)) {
          continue;
        }
        totalDebit += line.debit;
        totalCredit += line.credit;
        txs.add({
          'date': entry.date.toIso8601String().split('T').first,
          'entryNumber': entry.referenceNumber,
          'referenceType': entry.sourceTransaction,
          'description': line.description.isNotEmpty ? line.description : entry.description,
          'debit': line.debit,
          'credit': line.credit,
          'runningBalance': opening + (isCustomer ? (totalDebit - totalCredit) : (totalCredit - totalDebit)),
        });
      }
    }

    // Fallback: if journalEntries isn't loaded yet or lacks matching lines locally,
    // derive immediately from local Invoices / Credit Notes / Vouchers / Bills.
    if (txs.isEmpty && isCustomer && party.customerId != null) {
      final custStmt = buildLocalCustomerStatement(
        party.customerId!,
        startDate: startDate?.toIso8601String().split('T').first,
        endDate: endDate?.toIso8601String().split('T').first,
      );
      final rawTxs = (custStmt['transactions'] as List?) ?? [];
      final mapped = rawTxs.map((e) {
        final m = e as Map<String, dynamic>;
        return {
          'date': (m['date']?.toString() ?? '').split('T').first,
          'entryNumber': m['reference']?.toString() ?? '',
          'referenceType': m['type']?.toString() ?? 'INVOICE',
          'description': m['description']?.toString() ?? '',
          'debit': (m['debit'] as num?)?.toDouble() ?? 0.0,
          'credit': (m['credit'] as num?)?.toDouble() ?? 0.0,
          'runningBalance': (m['runningBalance'] as num?)?.toDouble() ?? 0.0,
        };
      }).toList();
      return {
        'openingBalance': (custStmt['openingBalance'] as num?)?.toDouble() ?? 0.0,
        'totalDebit': (custStmt['totalInvoiced'] as num?)?.toDouble() ?? 0.0,
        'totalCredit': (custStmt['totalPaid'] as num?)?.toDouble() ?? 0.0,
        'closingBalance': (custStmt['closingBalance'] as num?)?.toDouble() ?? 0.0,
        'transactions': mapped,
      };
    }

    if (txs.isEmpty && !isCustomer && party.supplierId != null) {
      final bills = purchaseBills.where((b) => b.supplierId == party.supplierId).toList();
      final creditExps = expenses.where((e) => e.isCredit && e.supplierId == party.supplierId).toList();
      final pvs = paymentVouchers.where((p) => p.supplierId == party.supplierId && !p.isVoid).toList();
      final vcs = vendorCredits.where((v) => v.supplierId == party.supplierId && v.status.toUpperCase() != 'VOID').toList();
      final events = <Map<String, dynamic>>[];
      for (final exp in creditExps) {
        final tot = _roundBhd(exp.amount + exp.taxAmount);
        if (startCutoff != null && exp.date.isBefore(startCutoff)) {
          opening += tot;
          continue;
        }
        if (endCutoff != null && exp.date.isAfter(endCutoff)) continue;
        events.add({
          'date': exp.date,
          'entryNumber': exp.expenseCode,
          'referenceType': 'EXPENSE',
          'description': 'Unpaid Expense (${exp.category}): ${exp.description}',
          'debit': 0.0,
          'credit': tot,
        });
      }
      for (final b in bills) {
        if (b.status.toUpperCase() == 'CANCELLED') continue;
        if (startCutoff != null && b.billDate.isBefore(startCutoff)) {
          opening += b.totalAmount;
          continue;
        }
        if (endCutoff != null && b.billDate.isAfter(endCutoff)) continue;
        events.add({
          'ts': b.billDate.millisecondsSinceEpoch,
          'date': b.billDate.toIso8601String().split('T').first,
          'entryNumber': b.billNumber,
          'referenceType': 'PURCHASE_BILL',
          'description': 'Purchase Bill ${b.billNumber}',
          'debit': 0.0,
          'credit': b.totalAmount,
        });
      }
      for (final pv in pvs) {
        if (startCutoff != null && pv.issueDate.isBefore(startCutoff)) {
          opening -= pv.amount;
          continue;
        }
        if (endCutoff != null && pv.issueDate.isAfter(endCutoff)) continue;
        events.add({
          'ts': pv.issueDate.millisecondsSinceEpoch + 1,
          'date': pv.issueDate.toIso8601String().split('T').first,
          'entryNumber': pv.voucherNumber,
          'referenceType': 'PAYMENT_VOUCHER',
          'description': 'Payment Voucher ${pv.voucherNumber}',
          'debit': pv.amount,
          'credit': 0.0,
        });
      }
      for (final vc in vcs) {
        if (startCutoff != null && vc.issueDate.isBefore(startCutoff)) {
          opening -= vc.totalAmount;
          continue;
        }
        if (endCutoff != null && vc.issueDate.isAfter(endCutoff)) continue;
        events.add({
          'ts': vc.issueDate.millisecondsSinceEpoch + 2,
          'date': vc.issueDate.toIso8601String().split('T').first,
          'entryNumber': vc.creditNumber,
          'referenceType': 'VENDOR_CREDIT',
          'description': 'Vendor Credit ${vc.creditNumber}',
          'debit': vc.totalAmount,
          'credit': 0.0,
        });
      }
      events.sort((a, b) => (a['ts'] as int).compareTo(b['ts'] as int));
      for (final ev in events) {
        final d = ev['debit'] as double;
        final c = ev['credit'] as double;
        totalDebit += d;
        totalCredit += c;
        txs.add({
          'date': ev['date'],
          'entryNumber': ev['entryNumber'],
          'referenceType': ev['referenceType'],
          'description': ev['description'],
          'debit': d,
          'credit': c,
          'runningBalance': opening + (totalCredit - totalDebit),
        });
      }
    }

    final closing = opening + (isCustomer ? (totalDebit - totalCredit) : (totalCredit - totalDebit));
    return {
      'openingBalance': opening,
      'totalDebit': totalDebit,
      'totalCredit': totalCredit,
      'closingBalance': closing,
      'transactions': txs,
    };
  }

  Future<({bool success, String message})> setInvoiceDueDate(
    String invoiceId,
    DateTime dueDate, {
    String? paymentTerms,
  }) async {
    try {
      await apiClient.patchJson('/api/v1/invoices/$invoiceId/due-date', {
        'dueDate': dueDate.toIso8601String(),
        if (paymentTerms != null && paymentTerms.trim().isNotEmpty) 'paymentTerms': paymentTerms.trim(),
      });
      await Future.wait([loadInvoicingAndCustomers(), loadReceivablesAging()]);
      return (success: true, message: 'Invoice due date updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<void> loadAccountHierarchy() async {
    final compId = authService.currentCompany?.id ?? '';
    final res = await _safeFetch(() => apiClient.getJson('/api/v1/accounting/groups/tree'));
    if (res != null && res['groups'] is List) {
      accountHierarchy = AccountHierarchyTreeModel.fromJson(res);
      if (compId.isNotEmpty) unawaited(LocalRepository.saveAccountHierarchy(accountHierarchy!, compId));
      notifyListeners();
    }
  }

  Future<({bool success, String message})> createAccountGroup(Map<String, dynamic> body) async {
    try {
      await apiClient.postJson('/api/v1/accounting/groups', body);
      await loadAccounting();
      return (success: true, message: 'Account group created.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> updateAccountGroup(String groupId, Map<String, dynamic> body) async {
    try {
      await apiClient.patchJson('/api/v1/accounting/groups/$groupId', body);
      await loadAccounting();
      return (success: true, message: 'Account group updated.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<({bool success, String message})> deleteAccountGroup(String groupId) async {
    try {
      await apiClient.deleteJson('/api/v1/accounting/groups/$groupId');
      await loadAccounting();
      return (success: true, message: 'Account group deleted.');
    } on ApiException catch (e) {
      return (success: false, message: e.message);
    }
  }

  Future<AgingReportModel?> loadReceivablesAging({DateTime? asOfDate, String? partyId}) async {
    isLoadingAging = true;
    notifyListeners();
    try {
      final endpoint = partyId != null && partyId.isNotEmpty
          ? '/api/v1/aging/receivables/$partyId'
          : '/api/v1/aging/receivables';
      final res = await _safeFetch(() => apiClient.getJson(endpoint, query: {
            if (asOfDate != null) 'asOfDate': asOfDate.toIso8601String().split('T').first,
          }));
      if (res != null && res['summary'] != null) {
        final parsed = AgingReportModel.fromJson(res);
        if (partyId == null || partyId.isEmpty) {
          receivablesAging = parsed;
        }
        return parsed;
      }
      return null;
    } finally {
      isLoadingAging = false;
      notifyListeners();
    }
  }

  Future<AgingReportModel?> loadPayablesAging({DateTime? asOfDate, String? partyId}) async {
    isLoadingAging = true;
    notifyListeners();
    try {
      final endpoint = partyId != null && partyId.isNotEmpty
          ? '/api/v1/aging/payables/$partyId'
          : '/api/v1/aging/payables';
      final res = await _safeFetch(() => apiClient.getJson(endpoint, query: {
            if (asOfDate != null) 'asOfDate': asOfDate.toIso8601String().split('T').first,
          }));
      if (res != null && res['summary'] != null) {
        final parsed = AgingReportModel.fromJson(res);
        if (partyId == null || partyId.isEmpty) {
          payablesAging = parsed;
        }
        return parsed;
      }
      return null;
    } finally {
      isLoadingAging = false;
      notifyListeners();
    }
  }
}
