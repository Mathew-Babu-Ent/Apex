import 'package:flutter/material.dart';
import '../../core/config/platform_helper.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/bahrain_bank_presets.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/xlsx_export_helper.dart';
import '../../core/widgets/status_badge.dart';

/// Month-1 Books Onboarding, Messy Category Cleanup, Accountant Handover Pack (.xlsx),
/// and Reversible Import Batch Workbench (`v1.2.1`).
class Month1OnboardingDialog extends StatefulWidget {
  final int initialTab;

  const Month1OnboardingDialog({super.key, this.initialTab = 0});

  static Future<void> open(BuildContext context, {int initialTab = 0}) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Month1OnboardingDialog(initialTab: initialTab),
    );
  }

  @override
  State<Month1OnboardingDialog> createState() => _Month1OnboardingDialogState();
}

class _Month1OnboardingDialogState extends State<Month1OnboardingDialog> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _cutOffCtrl = TextEditingController(
    text: DateTime(DateTime.now().year, DateTime.now().month, 1).toIso8601String().split('T').first,
  );
  bool _busy = false;
  bool _loadedMeta = false;
  String? _statusMsg;
  bool _statusOk = true;

  // Tab 1: Opening Trial Balance
  final _tbCsvCtrl = TextEditingController();
  bool _plugTo3090 = true;

  // Tab 2: Opening AR / AP
  final _subledgerCsvCtrl = TextEditingController();
  bool _subledgerPostGl = true;

  // Tab 3: Opening Inventory & Messy Expenses
  int _tab3Mode = 0; // 0 = Expenses Cleanup, 1 = Opening Inventory
  final _inventoryCsvCtrl = TextEditingController();
  bool _inventoryPostGl = true;
  final _expensesCsvCtrl = TextEditingController();
  final List<Map<String, dynamic>> _parsedExpenseRows = [];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this, initialIndex: widget.initialTab.clamp(0, 3));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loadedMeta) {
      _loadedMeta = true;
      ApexScope.of(context).apexStore.loadOnboardingMetadata();
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    _cutOffCtrl.dispose();
    _tbCsvCtrl.dispose();
    _subledgerCsvCtrl.dispose();
    _inventoryCsvCtrl.dispose();
    _expensesCsvCtrl.dispose();
    super.dispose();
  }

  void _setFeedback(bool ok, String msg) {
    if (!mounted) return;
    setState(() {
      _statusOk = ok;
      _statusMsg = msg;
    });
  }

  Future<void> _pickFileInto(TextEditingController ctrl, {bool parseMessyExpenses = false}) async {
    final picked = await PlatformHelper.pickSpreadsheetFile();
    if (picked == null || !mounted) return;
    ctrl.text = picked.csvOrTextContent;
    if (parseMessyExpenses) {
      _parseMessyExpenses();
    } else {
      setState(() {});
    }
    final lineCount = picked.csvOrTextContent
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .length;
    _setFeedback(true, 'Loaded "${picked.fileName}" ($lineCount row(s) detected).');
  }

  int _findHeaderIndex(List<String> headers, List<String> candidates) {
    final lower = headers.map((e) => e.trim().toLowerCase()).toList();
    for (final cand in candidates) {
      final idx = lower.indexWhere((h) => h == cand || h.contains(cand));
      if (idx >= 0) return idx;
    }
    return -1;
  }

  List<Map<String, dynamic>> _parseTrialBalanceRows() {
    final rows = BahrainBankPresetHelper.parseCsvRows(_tbCsvCtrl.text);
    if (rows.length < 2) return const [];
    final h = rows.first;
    final codeIdx = _findHeaderIndex(h, ['code', 'account code', 'acc code', 'gl']);
    final nameIdx = _findHeaderIndex(h, ['name', 'account name', 'account', 'title']);
    final debitIdx = _findHeaderIndex(h, ['debit', 'dr']);
    final creditIdx = _findHeaderIndex(h, ['credit', 'cr']);
    final memoIdx = _findHeaderIndex(h, ['memo', 'note', 'description']);

    final out = <Map<String, dynamic>>[];
    for (int i = 1; i < rows.length; i++) {
      final r = rows[i];
      String cell(int idx) => (idx >= 0 && idx < r.length) ? r[idx].trim() : '';
      final code = cell(codeIdx >= 0 ? codeIdx : 0);
      if (code.isEmpty) continue;
      final dr = BahrainBankPresetHelper.parseBhdNumber(cell(debitIdx >= 0 ? debitIdx : 2));
      final cr = BahrainBankPresetHelper.parseBhdNumber(cell(creditIdx >= 0 ? creditIdx : 3));
      if (dr == 0 && cr == 0) continue;
      out.add({
        'accountCode': code,
        if (cell(nameIdx >= 0 ? nameIdx : 1).isNotEmpty) 'accountName': cell(nameIdx >= 0 ? nameIdx : 1),
        'debit': dr,
        'credit': cr,
        if (cell(memoIdx).isNotEmpty) 'memo': cell(memoIdx),
      });
    }
    return out;
  }

  List<Map<String, dynamic>> _parseSubledgerRows() {
    final rows = BahrainBankPresetHelper.parseCsvRows(_subledgerCsvCtrl.text);
    if (rows.length < 2) return const [];
    final h = rows.first;
    final kindIdx = _findHeaderIndex(h, ['type', 'kind', 'ledger']);
    final nameIdx = _findHeaderIndex(h, ['name', 'customer', 'supplier', 'vendor', 'party']);
    final balIdx = _findHeaderIndex(h, ['balance', 'amount', 'opening', 'due', 'bhd']);
    final emailIdx = _findHeaderIndex(h, ['email']);
    final phoneIdx = _findHeaderIndex(h, ['phone', 'mobile']);
    final vatIdx = _findHeaderIndex(h, ['vat', 'trn']);
    final refIdx = _findHeaderIndex(h, ['ref', 'invoice', 'bill']);
    final dueIdx = _findHeaderIndex(h, ['due date', 'due']);

    final out = <Map<String, dynamic>>[];
    for (int i = 1; i < rows.length; i++) {
      final r = rows[i];
      String cell(int idx) => (idx >= 0 && idx < r.length) ? r[idx].trim() : '';
      final rawKind = cell(kindIdx >= 0 ? kindIdx : 0).toUpperCase();
      final kind = (rawKind.contains('SUP') || rawKind.contains('VEN') || rawKind == 'AP') ? 'SUPPLIER' : 'CUSTOMER';
      final name = cell(nameIdx >= 0 ? nameIdx : 1);
      final bal = BahrainBankPresetHelper.parseBhdNumber(cell(balIdx >= 0 ? balIdx : 2));
      if (name.isEmpty || bal <= 0) continue;
      out.add({
        'kind': kind,
        'name': name,
        'openingBalance': bal,
        if (cell(emailIdx).isNotEmpty) 'email': cell(emailIdx),
        if (cell(phoneIdx).isNotEmpty) 'phone': cell(phoneIdx),
        if (cell(vatIdx).isNotEmpty) 'vatNumber': cell(vatIdx),
        if (cell(refIdx).isNotEmpty) 'referenceNumber': cell(refIdx),
        if (cell(dueIdx).isNotEmpty) 'dueDate': BahrainBankPresetHelper.normalizeDate(cell(dueIdx)),
      });
    }
    return out;
  }

  List<Map<String, dynamic>> _parseInventoryRows() {
    final rows = BahrainBankPresetHelper.parseCsvRows(_inventoryCsvCtrl.text);
    if (rows.length < 2) return const [];
    final h = rows.first;
    final skuIdx = _findHeaderIndex(h, ['sku', 'code', 'item code']);
    final nameIdx = _findHeaderIndex(h, ['name', 'product', 'item', 'title']);
    final catIdx = _findHeaderIndex(h, ['category', 'group']);
    final unitIdx = _findHeaderIndex(h, ['unit', 'uom']);
    final qtyIdx = _findHeaderIndex(h, ['qty', 'quantity', 'stock', 'on hand']);
    final costIdx = _findHeaderIndex(h, ['cost', 'purchase cost', 'unit cost']);
    final priceIdx = _findHeaderIndex(h, ['price', 'selling price', 'retail']);
    final taxIdx = _findHeaderIndex(h, ['vat', 'tax']);

    final out = <Map<String, dynamic>>[];
    for (int i = 1; i < rows.length; i++) {
      final r = rows[i];
      String cell(int idx) => (idx >= 0 && idx < r.length) ? r[idx].trim() : '';
      final sku = cell(skuIdx >= 0 ? skuIdx : 0);
      final name = cell(nameIdx >= 0 ? nameIdx : 1);
      if (sku.isEmpty || name.isEmpty) continue;
      final qty = BahrainBankPresetHelper.parseBhdNumber(cell(qtyIdx >= 0 ? qtyIdx : 4));
      final cost = BahrainBankPresetHelper.parseBhdNumber(cell(costIdx >= 0 ? costIdx : 5));
      final price = BahrainBankPresetHelper.parseBhdNumber(cell(priceIdx >= 0 ? priceIdx : 6));
      final rawTax = BahrainBankPresetHelper.parseBhdNumber(cell(taxIdx));
      final taxRate = rawTax > 1 ? rawTax / 100.0 : (taxIdx >= 0 && cell(taxIdx).isNotEmpty ? rawTax : 0.10);
      out.add({
        'sku': sku,
        'name': name,
        if (cell(catIdx).isNotEmpty) 'categoryName': cell(catIdx),
        'unit': cell(unitIdx).isNotEmpty ? cell(unitIdx) : 'pcs',
        'quantity': qty,
        'purchaseCost': cost,
        'sellingPrice': price,
        'taxRate': taxRate,
      });
    }
    return out;
  }

  void _parseMessyExpenses() {
    final store = ApexScope.of(context).apexStore;
    final rows = BahrainBankPresetHelper.parseCsvRows(_expensesCsvCtrl.text);
    _parsedExpenseRows.clear();
    if (rows.length >= 2) {
      final h = rows.first;
      final dateIdx = _findHeaderIndex(h, ['date', 'expense date']);
      final descIdx = _findHeaderIndex(h, ['description', 'merchant', 'memo', 'details', 'item']);
      final catIdx = _findHeaderIndex(h, ['category', 'type', 'bucket', 'messy']);
      final amtIdx = _findHeaderIndex(h, ['amount', 'net', 'total', 'bhd']);
      final vatIdx = _findHeaderIndex(h, ['vat', 'tax']);
      final methodIdx = _findHeaderIndex(h, ['method', 'payment', 'source']);

      for (int i = 1; i < rows.length; i++) {
        final r = rows[i];
        String cell(int idx) => (idx >= 0 && idx < r.length) ? r[idx].trim() : '';
        final desc = cell(descIdx >= 0 ? descIdx : 1);
        final amt = BahrainBankPresetHelper.parseBhdNumber(cell(amtIdx >= 0 ? amtIdx : 3)).abs();
        if (desc.isEmpty || amt <= 0) continue;

        final rawCat = cell(catIdx >= 0 ? catIdx : 2);
        final suggested = store.suggestRuleForDescription('$desc $rawCat');
        final guessed = _guessCategoryFromText('$desc $rawCat');
        final rawDate = BahrainBankPresetHelper.normalizeDate(cell(dateIdx >= 0 ? dateIdx : 0));
        final rawVat = vatIdx >= 0 && cell(vatIdx).isNotEmpty
            ? BahrainBankPresetHelper.parseBhdNumber(cell(vatIdx)).abs()
            : 0.0;
        final methodRaw = cell(methodIdx).toUpperCase();
        final method = methodRaw.contains('CASH') && !methodRaw.contains('PETTY')
            ? 'CASH'
            : (methodRaw.contains('PETTY') ? 'PETTY_CASH' : 'BANK_TRANSFER');

        _parsedExpenseRows.add({
          'expenseDate': rawDate.isNotEmpty ? rawDate : _cutOffCtrl.text.trim(),
          'description': desc,
          'sourceCategory': rawCat.isEmpty ? 'Uncategorized' : rawCat,
          'targetCategoryName': suggested?.categoryName ?? guessed.categoryName,
          'accountCode': suggested?.accountCode ?? guessed.accountCode,
          'amount': amt,
          'taxAmount': rawVat,
          'paymentMethod': method,
          'saveRule': suggested == null,
          'ruleKeyword': desc.split(RegExp(r'\s+')).first.toUpperCase(),
        });
      }
    }
    setState(() {});
  }

  ({String categoryName, String accountCode}) _guessCategoryFromText(String text) {
    final l = text.toLowerCase();
    if (l.contains('rent') || l.contains('lease') || l.contains('shop')) {
      return (categoryName: 'Rent & Lease', accountCode: '6010');
    }
    if (l.contains('salary') || l.contains('wage') || l.contains('payroll') || l.contains('staff')) {
      return (categoryName: 'Salaries & Wages', accountCode: '6020');
    }
    if (l.contains('ewa') || l.contains('electric') || l.contains('water') || l.contains('util')) {
      return (categoryName: 'Electricity & Water (EWA)', accountCode: '6030');
    }
    if (l.contains('batelco') || l.contains('zain') || l.contains('stc') || l.contains('internet') || l.contains('phone')) {
      return (categoryName: 'Internet & Telecom', accountCode: '6040');
    }
    if (l.contains('ad') || l.contains('market') || l.contains('instagram') || l.contains('meta') || l.contains('google')) {
      return (categoryName: 'Marketing & Advertising', accountCode: '6050');
    }
    if (l.contains('stationery') || l.contains('supply') || l.contains('supplies') || l.contains('office')) {
      return (categoryName: 'Office Supplies', accountCode: '6060');
    }
    return (categoryName: 'Other', accountCode: '6090');
  }

  Future<void> _submitTrialBalance() async {
    final lines = _parseTrialBalanceRows();
    if (lines.isEmpty) {
      _setFeedback(false, 'No valid Trial Balance rows parsed. Load a CSV/XLSX or paste rows first.');
      return;
    }
    setState(() => _busy = true);
    final res = await ApexScope.of(context).apexStore.importOpeningTrialBalance(
          cutOffDate: _cutOffCtrl.text.trim(),
          plugToOpeningBalanceEquity: _plugTo3090,
          lines: lines,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    _setFeedback(res.success, res.message);
  }

  Future<void> _submitSubledgers() async {
    final rows = _parseSubledgerRows();
    if (rows.isEmpty) {
      _setFeedback(false, 'No valid Customer/Supplier opening balance rows parsed.');
      return;
    }
    setState(() => _busy = true);
    final res = await ApexScope.of(context).apexStore.importSubledgers(
          cutOffDate: _cutOffCtrl.text.trim(),
          postAccountingEntry: _subledgerPostGl,
          rows: rows,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    _setFeedback(res.success, res.message);
  }

  Future<void> _submitInventory() async {
    final rows = _parseInventoryRows();
    if (rows.isEmpty) {
      _setFeedback(false, 'No valid inventory rows parsed (need SKU + Name + Qty).');
      return;
    }
    setState(() => _busy = true);
    final res = await ApexScope.of(context).apexStore.importInventoryBatch(
          cutOffDate: _cutOffCtrl.text.trim(),
          postAccountingEntry: _inventoryPostGl,
          rows: rows,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    _setFeedback(res.success, res.message);
  }

  Future<void> _submitMessyExpenses() async {
    if (_parsedExpenseRows.isEmpty) {
      _parseMessyExpenses();
    }
    if (_parsedExpenseRows.isEmpty) {
      _setFeedback(false, 'No valid expense rows found to normalize & post.');
      return;
    }
    setState(() => _busy = true);
    final payload = _parsedExpenseRows.map((r) {
      final kw = r['ruleKeyword']?.toString().trim() ?? '';
      return <String, dynamic>{
        'expenseDate': r['expenseDate'],
        'description': r['description'],
        'sourceCategory': r['sourceCategory'],
        'targetCategoryName': r['targetCategoryName'],
        'accountCode': r['accountCode'],
        'amount': r['amount'],
        'taxAmount': r['taxAmount'],
        'paymentMethod': r['paymentMethod'],
        if (r['saveRule'] == true && kw.length >= 2) 'saveRuleKeyword': kw,
      };
    }).toList();

    final res = await ApexScope.of(context).apexStore.importCategorizedExpenses(
          cutOffDate: _cutOffCtrl.text.trim(),
          rows: payload,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    _setFeedback(res.success, res.message);
  }

  Future<void> _downloadHandoverWorkbook() async {
    final store = ApexScope.of(context).apexStore;
    final company = ApexScope.of(context).authService.currentCompany;
    final coaRows = <List<XlsxCell>>[
      [
        const XlsxCell('Account Code', styleIndex: 2),
        const XlsxCell('Account Name', styleIndex: 2),
        const XlsxCell('Category', styleIndex: 2),
        const XlsxCell('Balance (BHD)', styleIndex: 2),
      ],
      for (final acc in store.chartOfAccounts)
        [
          XlsxCell(acc.code),
          XlsxCell(acc.name),
          XlsxCell(acc.category),
          XlsxCell(acc.currentBalance, styleIndex: 3),
        ],
    ];
    final invRows = <List<XlsxCell>>[
      [
        const XlsxCell('SKU', styleIndex: 2),
        const XlsxCell('Product Name', styleIndex: 2),
        const XlsxCell('Stock Qty', styleIndex: 2),
        const XlsxCell('Unit Cost (BHD)', styleIndex: 2),
        const XlsxCell('Valuation (BHD)', styleIndex: 2),
      ],
      for (final p in store.products)
        [
          XlsxCell(p.sku),
          XlsxCell(p.name),
          XlsxCell(p.stockQuantity, styleIndex: 3),
          XlsxCell(p.purchaseCost, styleIndex: 3),
          XlsxCell(p.stockQuantity * p.purchaseCost, styleIndex: 3),
        ],
    ];
    final expRows = <List<XlsxCell>>[
      [
        const XlsxCell('Date', styleIndex: 2),
        const XlsxCell('Category', styleIndex: 2),
        const XlsxCell('Description', styleIndex: 2),
        const XlsxCell('Method', styleIndex: 2),
        const XlsxCell('Total (BHD)', styleIndex: 2),
      ],
      for (final e in store.expenses)
        [
          XlsxCell(e.date.toIso8601String().split('T').first),
          XlsxCell(e.category),
          XlsxCell(e.description),
          XlsxCell(e.paymentSource),
          XlsxCell(e.amount, styleIndex: 3),
        ],
    ];
    final batchRows = <List<XlsxCell>>[
      [
        const XlsxCell('Batch ID', styleIndex: 2),
        const XlsxCell('Type', styleIndex: 2),
        const XlsxCell('Cut-Off Date', styleIndex: 2),
        const XlsxCell('Status', styleIndex: 2),
        const XlsxCell('Summary', styleIndex: 2),
      ],
      for (final b in store.importBatches)
        [
          XlsxCell(b.id),
          XlsxCell(b.batchType),
          XlsxCell(b.cutOffDate),
          XlsxCell(b.status),
          XlsxCell(b.summary),
        ],
    ];

    final bytes = XlsxExportHelper.buildWorkbook([
      XlsxSheetSpec(name: 'Trial Balance', rows: coaRows, columnWidths: [14, 34, 16, 18]),
      XlsxSheetSpec(name: 'Inventory Stock', rows: invRows, columnWidths: [16, 34, 14, 16, 18]),
      XlsxSheetSpec(name: 'Expenses Ledger', rows: expRows, columnWidths: [14, 24, 38, 16, 16]),
      XlsxSheetSpec(name: 'Import Batches', rows: batchRows, columnWidths: [24, 18, 14, 14, 42]),
    ]);

    final dir = await store.ensureDefaultReceiptsFolder();
    final safeComp = (company?.name ?? 'Apex').replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final stamp = DateTime.now().toIso8601String().split('T').first;
    final savedPath = await PlatformHelper.saveFileToDirectory(
      dir,
      'Month1_Handover_Pack_${safeComp}_$stamp.xlsx',
      bytes,
    );
    _setFeedback(true, 'Saved 4-sheet Accountant Handover Pack (.xlsx) to $savedPath');
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SizedBox(
        width: 960,
        height: 680,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 16, 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccentLight,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.auto_fix_high_outlined, color: AppColors.primaryAccent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Month-1 Books Onboarding & Cleanup Wizard', style: AppTypography.cardHeading),
                        Text(
                          'Migrate spreadsheets (.csv / .xlsx), normalize messy categories, learn auto-rules, and export Accountant Handover Packs.',
                          style: AppTypography.metadata,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 150,
                    child: TextField(
                      controller: _cutOffCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Cut-Off Date',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Close Wizard',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),

            TabBar(
              controller: _tabs,
              isScrollable: true,
              labelColor: AppColors.primaryAccent,
              unselectedLabelColor: AppColors.secondaryText,
              indicatorColor: AppColors.primaryAccent,
              tabs: const [
                Tab(text: '1. Opening Trial Balance'),
                Tab(text: '2. Open AR & AP'),
                Tab(text: '3. Messy Expenses & Stock'),
                Tab(text: '4. Rules, Handover & Undo'),
              ],
            ),
            const Divider(height: 1, color: AppColors.border),

            if (_statusMsg != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                color: _statusOk ? AppColors.successLight : AppColors.dangerLight,
                child: Row(
                  children: [
                    Icon(_statusOk ? Icons.check_circle_outline : Icons.error_outline,
                        size: 16, color: _statusOk ? AppColors.success : AppColors.danger),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _statusMsg!,
                        style: TextStyle(fontSize: 12.5, color: _statusOk ? AppColors.success : AppColors.danger),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 15),
                      onPressed: () => setState(() => _statusMsg = null),
                    ),
                  ],
                ),
              ),

            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _buildTrialBalanceTab(),
                  _buildSubledgersTab(),
                  _buildExpensesAndStockTab(store),
                  _buildRulesAndBatchesTab(store),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrialBalanceTab() {
    final parsed = _parseTrialBalanceRows();
    final drSum = parsed.fold(0.0, (s, r) => s + ((r['debit'] as num?)?.toDouble() ?? 0.0));
    final crSum = parsed.fold(0.0, (s, r) => s + ((r['credit'] as num?)?.toDouble() ?? 0.0));
    final diff = drSum - crSum;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _pickFileInto(_tbCsvCtrl),
                icon: const Icon(Icons.upload_file_outlined, size: 17),
                label: const Text('Pick CSV / Excel (.xlsx)'),
              ),
              TextButton.icon(
                onPressed: () {
                  _tbCsvCtrl.text =
                      'Account Code,Account Name,Debit,Credit,Memo\n'
                      '1010,Cash on Hand,450.000,0,\n'
                      '1020,Bank,3800.000,0,\n'
                      '3010,Owner Capital,0,4250.000,Opening Equity';
                  setState(() {});
                },
                icon: const Icon(Icons.playlist_add, size: 17),
                label: const Text('Load Sample CSV'),
              ),
              const Spacer(),
              Text(
                'Parsed: ${parsed.length} row(s)  |  DR ${CurrencyFormatter.formatBHD(drSum)}  •  CR ${CurrencyFormatter.formatBHD(crSum)}',
                style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: TextField(
              controller: _tbCsvCtrl,
              maxLines: null,
              expands: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Trial Balance CSV (Account Code, Account Name, Debit, Credit, Memo)',
                alignLabelWithHint: true,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _plugTo3090,
                  onChanged: (v) => setState(() => _plugTo3090 = v ?? true),
                  title: Text(
                    'Plug any imbalance (${CurrencyFormatter.formatBHD(diff.abs())}) automatically into 3090 Opening Balance Equity',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                onPressed: _busy ? null : _submitTrialBalance,
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: const Text('Post Opening Trial Balance'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSubledgersTab() {
    final parsed = _parseSubledgerRows();
    final arCount = parsed.where((r) => r['kind'] == 'CUSTOMER').length;
    final apCount = parsed.where((r) => r['kind'] == 'SUPPLIER').length;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _pickFileInto(_subledgerCsvCtrl),
                icon: const Icon(Icons.upload_file_outlined, size: 17),
                label: const Text('Pick CSV / Excel (.xlsx)'),
              ),
              TextButton.icon(
                onPressed: () {
                  _subledgerCsvCtrl.text =
                      'Type,Name,Opening Balance,Reference,Due Date,Email,Phone\n'
                      'CUSTOMER,Almoayyed Trading W.L.L.,650.000,OPN-AR-01,2026-11-15,ap@almoayyed.bh,+97317000001\n'
                      'SUPPLIER,Bahrain Wholesale Supply,280.500,OPN-AP-01,2026-11-20,accounts@bws.bh,+97317000002';
                  setState(() {});
                },
                icon: const Icon(Icons.playlist_add, size: 17),
                label: const Text('Load Sample AR/AP'),
              ),
              const Spacer(),
              Text('Parsed: $arCount Customer(s), $apCount Supplier(s)',
                  style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: TextField(
              controller: _subledgerCsvCtrl,
              maxLines: null,
              expands: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Subledgers CSV (Type [CUSTOMER|SUPPLIER], Name, Opening Balance, Reference, Due Date)',
                alignLabelWithHint: true,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _subledgerPostGl,
                  onChanged: (v) => setState(() => _subledgerPostGl = v ?? true),
                  title: const Text(
                    'Also post GL offset to 1100 AR / 2010 AP vs 3090 (uncheck if already inside Trial Balance)',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                onPressed: _busy ? null : _submitSubledgers,
                icon: const Icon(Icons.people_outline, size: 18),
                label: const Text('Import Open AR & AP'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildExpensesAndStockTab(dynamic store) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('Messy Expenses Cleanup'), icon: Icon(Icons.cleaning_services_outlined, size: 16)),
                  ButtonSegment(value: 1, label: Text('Opening Inventory Stock'), icon: Icon(Icons.inventory_2_outlined, size: 16)),
                ],
                selected: {_tab3Mode},
                onSelectionChanged: (s) => setState(() => _tab3Mode = s.first),
              ),
              const Spacer(),
              if (_tab3Mode == 0)
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _pickFileInto(_expensesCsvCtrl, parseMessyExpenses: true),
                  icon: const Icon(Icons.upload_file_outlined, size: 17),
                  label: const Text('Pick Messy Expenses CSV/XLSX'),
                )
              else
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _pickFileInto(_inventoryCsvCtrl),
                  icon: const Icon(Icons.upload_file_outlined, size: 17),
                  label: const Text('Pick Inventory CSV/XLSX'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_tab3Mode == 0) ...[
            Row(
              children: [
                TextButton.icon(
                  onPressed: () {
                    _expensesCsvCtrl.text =
                        'Date,Description,Category,Amount,VAT,Payment Method\n'
                        '2026-11-02,BATELCO FIBER MONTHLY,Phone/Misc/Etc,45.000,4.500,BANK_TRANSFER\n'
                        '2026-11-05,EWA UTILITY BILL,Bills,82.000,8.200,BANK_TRANSFER\n'
                        '2026-11-08,INSTAGRAM SPONSORED ADS,Misc Ads,30.000,0.000,BANK_TRANSFER';
                    _parseMessyExpenses();
                  },
                  icon: const Icon(Icons.playlist_add, size: 17),
                  label: const Text('Load Messy Sample'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _parseMessyExpenses,
                  icon: const Icon(Icons.auto_awesome, size: 17),
                  label: const Text('Parse & Auto-Categorize'),
                ),
                const Spacer(),
                Text('${_parsedExpenseRows.length} normalized row(s)', style: AppTypography.metadata),
              ],
            ),
            SizedBox(
              height: 110,
              child: TextField(
                controller: _expensesCsvCtrl,
                maxLines: null,
                expands: true,
                decoration: const InputDecoration(
                  labelText: 'Messy Expense Spreadsheet CSV (Date, Description, Old Category, Amount, VAT)',
                  alignLabelWithHint: true,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: _parsedExpenseRows.isEmpty
                    ? const Center(
                        child: Text('Paste or upload messy expense rows, then click "Parse & Auto-Categorize".',
                            style: TextStyle(color: AppColors.secondaryText)),
                      )
                    : ListView.separated(
                        itemCount: _parsedExpenseRows.length,
                        separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.border),
                        itemBuilder: (_, idx) {
                          final r = _parsedExpenseRows[idx];
                          final expAccounts = store.chartOfAccounts
                              .where((a) => (a.category as String).toUpperCase() == 'EXPENSE')
                              .toList();
                          return ListTile(
                            dense: true,
                            title: Text('${r['description']}  (${CurrencyFormatter.formatBHD((r['amount'] as num).toDouble())})'),
                            subtitle: Text('Source "${r['sourceCategory']}" -> Category "${r['targetCategoryName']}" (GL ${r['accountCode']})'),
                            trailing: SizedBox(
                              width: 220,
                              child: DropdownButton<String>(
                                isExpanded: true,
                                value: expAccounts.any((a) => a.code == r['accountCode']) ? r['accountCode'] as String : null,
                                hint: Text('${r['accountCode']} — ${r['targetCategoryName']}'),
                                items: expAccounts
                                    .map<DropdownMenuItem<String>>((a) => DropdownMenuItem(
                                          value: a.code,
                                          child: Text('${a.code} — ${a.name}', overflow: TextOverflow.ellipsis),
                                        ))
                                    .toList(),
                                onChanged: (code) {
                                  if (code == null) return;
                                  final acc = expAccounts.firstWhere((a) => a.code == code);
                                  setState(() {
                                    r['accountCode'] = acc.code;
                                    r['targetCategoryName'] = acc.name;
                                  });
                                },
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ElevatedButton.icon(
                  onPressed: _busy ? null : _submitMessyExpenses,
                  icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                  label: const Text('Normalize, Post Expenses & Save Rules'),
                ),
              ],
            ),
          ] else ...[
            Row(
              children: [
                TextButton.icon(
                  onPressed: () {
                    _inventoryCsvCtrl.text =
                        'SKU,Name,Category,Unit,Qty,Purchase Cost,Selling Price,VAT\n'
                        'SKU-101,Arabica Coffee Beans 1kg,Beverages,bag,25,6.500,12.000,0.10\n'
                        'SKU-102,Paper Cups 12oz (Box),Packaging,box,40,3.200,0.000,0.10';
                    setState(() {});
                  },
                  icon: const Icon(Icons.playlist_add, size: 17),
                  label: const Text('Load Sample Stock CSV'),
                ),
                const Spacer(),
                Text('Parsed: ${_parseInventoryRows().length} SKU(s)', style: AppTypography.metadata),
              ],
            ),
            Expanded(
              child: TextField(
                controller: _inventoryCsvCtrl,
                maxLines: null,
                expands: true,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Opening Inventory CSV (SKU, Name, Category, Unit, Qty, Purchase Cost, Selling Price, VAT)',
                  alignLabelWithHint: true,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _inventoryPostGl,
                    onChanged: (v) => setState(() => _inventoryPostGl = v ?? true),
                    title: const Text(
                      'Post GL valuation entry (DR 1200 Inventory / CR 3090 Opening Equity)',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: _busy ? null : _submitInventory,
                  icon: const Icon(Icons.inventory_2_outlined, size: 18),
                  label: const Text('Import Opening Inventory'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRulesAndBatchesTab(dynamic store) {
    final List<CategorizationRuleModel> rules = store.categorizationRules;
    final List<ImportBatchModel> batches = store.importBatches;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Left: Saved Merchant Keyword Rules
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Saved Merchant Rules (${rules.length})', style: AppTypography.cardHeading),
                    OutlinedButton.icon(
                      onPressed: _downloadHandoverWorkbook,
                      icon: const Icon(Icons.table_view_outlined, size: 16),
                      label: const Text('Handover (.xlsx)'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: rules.isEmpty
                        ? const Center(
                            child: Text('No keyword rules yet. Rules are saved from Messy Expenses or Bank Feed Post & Match.',
                                textAlign: TextAlign.center, style: TextStyle(color: AppColors.secondaryText)),
                          )
                        : ListView.separated(
                            itemCount: rules.length,
                            separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.border),
                            itemBuilder: (_, i) {
                              final r = rules[i];
                              return ListTile(
                                dense: true,
                                title: Text('"${r.keyword}" -> ${r.categoryName}', style: const TextStyle(fontWeight: FontWeight.w600)),
                                subtitle: Text('GL ${r.accountCode} (${r.accountName}) • VAT ${(r.vatRate * 100).round()}%'),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
                                  onPressed: () => store.deleteCategorizationRule(r.id),
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          // Right: Reversible Import Batches
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Month-1 Import Batches & Rollback (${batches.length})', style: AppTypography.cardHeading),
                const SizedBox(height: 8),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: batches.isEmpty
                        ? const Center(
                            child: Text('No Month-1 import batches recorded yet.',
                                style: TextStyle(color: AppColors.secondaryText)),
                          )
                        : ListView.separated(
                            itemCount: batches.length,
                            separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.border),
                            itemBuilder: (_, i) {
                              final b = batches[i];
                              final rolledBack = b.status == 'ROLLED_BACK';
                              return ListTile(
                                dense: true,
                                title: Row(
                                  children: [
                                    Expanded(child: Text(b.summary, style: const TextStyle(fontWeight: FontWeight.w600))),
                                    StatusBadge(
                                      label: b.status,
                                      variant: rolledBack ? BadgeVariant.neutral : BadgeVariant.success,
                                    ),
                                  ],
                                ),
                                subtitle: Text('${b.batchType} • Cut-off ${b.cutOffDate}'),
                                trailing: rolledBack
                                    ? null
                                    : TextButton(
                                        onPressed: _busy
                                            ? null
                                            : () async {
                                                setState(() => _busy = true);
                                                final res = await store.rollbackImportBatch(b.id);
                                                if (!mounted) return;
                                                setState(() => _busy = false);
                                                _setFeedback(res.success, res.message);
                                              },
                                        child: const Text('Rollback', style: TextStyle(color: AppColors.danger)),
                                      ),
                              );
                            },
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
