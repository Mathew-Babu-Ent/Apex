import 'dart:convert';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/apex_models.dart';
import 'local_database.dart';

/// Local SQLite repository for caching and instant offline retrieval of all business entities.
class LocalRepository {
  // =========================================================================
  // PRODUCTS
  // =========================================================================

  static Future<void> saveProducts(
    List<ProductModel> products,
    String companyId, {
    bool pruneMissing = false,
  }) async {
    if (!LocalDatabase.isInitialized) return;
    final db = LocalDatabase.instance;
    if (pruneMissing) {
      final keepIds = products.where((p) => p.isActive).map((p) => p.id).toSet();
      if (keepIds.isEmpty) {
        await db.delete('local_products', where: 'company_id = ?', whereArgs: [companyId]);
      } else {
        final placeholders = List.filled(keepIds.length, '?').join(',');
        await db.delete(
          'local_products',
          where: 'company_id = ? AND id NOT IN ($placeholders)',
          whereArgs: [companyId, ...keepIds],
        );
      }
    }
    if (products.isEmpty) return;
    final batch = db.batch();

    for (final p in products) {
      if (!p.isActive) continue;
      batch.insert(
        'local_products',
        {
          'id': p.id,
          'company_id': companyId,
          'sku': p.sku,
          'barcode': p.barcode,
          'name': p.name,
          'description': p.description,
          'cost_price': p.purchaseCost,
          'selling_price': p.sellingPrice,
          'stock_quantity': p.stockQuantity,
          'min_threshold': p.reorderThreshold,
          'category_id': p.categoryId,
          'category_name': p.category,
          'unit': p.unit,
          'tax_rate': p.taxRate,
          'created_at': p.createdAt.toIso8601String(),
          'updated_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<void> deleteProduct(String productId, String companyId) async {
    if (!LocalDatabase.isInitialized) return;
    await LocalDatabase.instance.delete(
      'local_products',
      where: 'id = ? AND company_id = ?',
      whereArgs: [productId, companyId],
    );
  }

  static Future<List<ProductModel>> loadProducts(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_products',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'name ASC',
    );

    return rows.map((r) {
      return ProductModel(
        id: r['id'] as String,
        name: r['name'] as String,
        description: r['description']?.toString(),
        sku: r['sku'] as String,
        barcode: r['barcode']?.toString() ?? '',
        category: r['category_name'] as String? ?? 'General',
        categoryId: r['category_id'] as String?,
        purchaseCost: (r['cost_price'] as num?)?.toDouble() ?? 0.0,
        sellingPrice: (r['selling_price'] as num?)?.toDouble() ?? 0.0,
        stockQuantity: (r['stock_quantity'] as num?)?.toInt() ?? 0,
        reorderThreshold: (r['min_threshold'] as num?)?.toInt() ?? 5,
        unit: r['unit'] as String? ?? 'pcs',
        taxRate: (r['tax_rate'] as num?)?.toDouble() ?? 0.10,
        createdAt: DateTime.tryParse(r['created_at'] as String? ?? r['updated_at'] as String? ?? '') ?? DateTime.now(),
      );
    }).toList();
  }

  // =========================================================================
  // SUPPLIERS & STOCK MOVEMENTS
  // =========================================================================

  static Future<void> saveSuppliers(List<SupplierModel> suppliers, String companyId) async {
    if (!LocalDatabase.isInitialized || suppliers.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final s in suppliers) {
      batch.insert(
        'local_suppliers',
        {
          'id': s.id,
          'company_id': companyId,
          'name': s.name,
          'contact_person': s.contactPerson,
          'email': s.email,
          'phone': s.phone,
          'created_at': s.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<SupplierModel>> loadSuppliers(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_suppliers',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'name ASC',
    );
    return rows.map((r) {
      return SupplierModel(
        id: r['id'] as String,
        name: r['name'] as String,
        contactPerson: r['contact_person']?.toString(),
        email: r['email']?.toString(),
        phone: r['phone']?.toString(),
        createdAt: DateTime.tryParse(r['created_at']?.toString() ?? '') ?? DateTime.now(),
      );
    }).toList();
  }

  static Future<void> saveStockMovements(
    List<StockMovementModel> movements,
    String companyId, {
    bool pruneMissing = false,
  }) async {
    if (!LocalDatabase.isInitialized) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    if (pruneMissing) {
      batch.delete('local_stock_movements', where: 'company_id = ?', whereArgs: [companyId]);
    }
    for (final m in movements) {
      batch.insert(
        'local_stock_movements',
        {
          'id': m.id,
          'company_id': companyId,
          'product_id': m.productId,
          'movement_type': m.type,
          'quantity': m.quantity,
          'date': m.date.toIso8601String(),
          'json_data': jsonEncode(m.toJson()),
          'created_at': m.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<void> deleteStockMovement(String movementId, String companyId) async {
    if (!LocalDatabase.isInitialized || companyId.isEmpty) return;
    final db = LocalDatabase.instance;
    await db.delete(
      'local_stock_movements',
      where: 'id = ? AND company_id = ?',
      whereArgs: [movementId, companyId],
    );
  }

  static Future<List<StockMovementModel>> loadStockMovements(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_stock_movements',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'date DESC',
    );
    return rows
        .map((r) {
          try {
            final d = jsonDecode(r['json_data'] as String? ?? '{}');
            if (d is Map<String, dynamic>) return StockMovementModel.fromJson(d);
          } catch (_) {}
          return null;
        })
        .whereType<StockMovementModel>()
        .toList();
  }

  // =========================================================================
  // CATEGORIES
  // =========================================================================

  static Future<void> saveCategories(List<ProductCategoryModel> categories, String companyId) async {
    if (!LocalDatabase.isInitialized || categories.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();

    for (final c in categories) {
      batch.insert(
        'local_categories',
        {
          'id': c.id,
          'company_id': companyId,
          'name': c.name,
          'color_hex': null,
          'updated_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<ProductCategoryModel>> loadCategories(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_categories',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'name ASC',
    );

    return rows.map((r) {
      return ProductCategoryModel(
        id: r['id'] as String,
        name: r['name'] as String,
        parentId: null,
      );
    }).toList();
  }

  // =========================================================================
  // CUSTOMERS
  // =========================================================================

  static Future<void> saveCustomers(List<CustomerModel> customers, String companyId) async {
    if (!LocalDatabase.isInitialized || customers.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();

    for (final c in customers) {
      batch.insert(
        'local_customers',
        {
          'id': c.id,
          'company_id': companyId,
          'name': c.name,
          'phone': c.phone,
          'email': c.email,
          'category': c.category,
          'cr_number': c.crNumber,
          'vat_number': c.vatNumber,
          'receivables_balance': c.receivablesBalance,
          'payables_balance': c.payablesBalance,
          'updated_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<CustomerModel>> loadCustomers(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_customers',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'name ASC',
    );

    return rows.map((r) {
      return CustomerModel(
        id: r['id'] as String,
        name: r['name'] as String,
        phone: r['phone'] as String? ?? '',
        email: r['email'] as String? ?? '',
        category: r['category'] as String? ?? 'REGULAR',
        crNumber: r['cr_number']?.toString() ?? '',
        vatNumber: r['vat_number']?.toString() ?? '',
        receivablesBalance: (r['receivables_balance'] as num?)?.toDouble() ?? 0.0,
        payablesBalance: (r['payables_balance'] as num?)?.toDouble() ?? 0.0,
      );
    }).toList();
  }

  // =========================================================================
  // INVOICES
  // =========================================================================

  static Future<void> saveInvoices(List<InvoiceModel> invoices, String companyId) async {
    if (!LocalDatabase.isInitialized || invoices.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();

    for (final inv in invoices) {
      batch.insert(
        'local_invoices',
        {
          'id': inv.id,
          'company_id': companyId,
          'invoice_number': inv.invoiceNumber,
          'invoice_type': inv.invoiceType,
          'category_label': inv.categoryLabel,
          'customer_id': inv.customerId,
          'customer_name': inv.customerName,
          'issue_date': inv.issueDate.toIso8601String(),
          'due_date': inv.dueDate.toIso8601String(),
          'subtotal': inv.subtotal,
          'tax_amount': inv.taxAmount,
          'total_amount': inv.totalAmount,
          'paid_amount': inv.paidAmount,
          'credited_amount': inv.creditedAmount,
          'status': inv.status,
          'notes': inv.notes,
          'order_number': inv.orderNumber,
          'subject': inv.subject,
          'payment_terms': inv.paymentTerms,
          'template_family': inv.templateFamily,
          'is_tax_inclusive': inv.isTaxInclusive ? 1 : 0,
          'customer_notes': inv.customerNotes,
          'terms_and_conditions': inv.termsAndConditions,
          'lines_json': jsonEncode(inv.lines.map((l) => l.toJson()).toList()),
          'is_read_only': inv.isReadOnlyEntry ? 1 : 0,
          'created_at': inv.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<void> saveInvoice(InvoiceModel invoice, String companyId) async {
    await saveInvoices([invoice], companyId);
  }

  static Future<List<InvoiceModel>> loadInvoices(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_invoices',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'issue_date DESC',
    );

    return rows.map((r) {
      List<InvoiceLineModel> parsedLines = const [];
      final rawLinesJson = r['lines_json'] as String?;
      if (rawLinesJson != null && rawLinesJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawLinesJson);
          if (decoded is List) {
            parsedLines = decoded
                .whereType<Map<String, dynamic>>()
                .map(InvoiceLineModel.fromJson)
                .toList();
          }
        } catch (_) {}
      }
      return InvoiceModel(
        id: r['id'] as String,
        invoiceNumber: r['invoice_number'] as String,
        invoiceType: r['invoice_type'] as String? ?? 'SALES',
        categoryLabel: r['category_label'] as String? ?? 'Sales / Tax Invoice',
        customerId: r['customer_id'] as String?,
        customerName: r['customer_name'] as String? ?? 'Walk-in Customer',
        issueDate: DateTime.tryParse(r['issue_date'] as String? ?? '') ?? DateTime.now(),
        dueDate: DateTime.tryParse(r['due_date'] as String? ?? '') ?? DateTime.now(),
        subtotal: (r['subtotal'] as num?)?.toDouble() ?? 0.0,
        taxAmount: (r['tax_amount'] as num?)?.toDouble() ?? 0.0,
        totalAmount: (r['total_amount'] as num?)?.toDouble() ?? 0.0,
        paidAmount: (r['paid_amount'] as num?)?.toDouble() ?? 0.0,
        creditedAmount: (r['credited_amount'] as num?)?.toDouble() ?? 0.0,
        status: r['status'] as String? ?? 'Issued',
        lines: parsedLines,
        notes: r['notes'] as String? ?? '',
        orderNumber: r['order_number'] as String?,
        subject: r['subject'] as String?,
        paymentTerms: (r['payment_terms'] as String?)?.isNotEmpty == true
            ? r['payment_terms'] as String
            : 'Due on Receipt',
        templateFamily: (r['template_family'] as String?)?.isNotEmpty == true
            ? r['template_family'] as String
            : 'APEX_MODERN',
        isTaxInclusive: (r['is_tax_inclusive'] as int?) == 1,
        customerNotes: r['customer_notes'] as String?,
        termsAndConditions: r['terms_and_conditions'] as String?,
        isReadOnlyEntry: (r['is_read_only'] as int?) == 1,
        createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ?? DateTime.now(),
      );
    }).toList();
  }

  // =========================================================================
  // EXPENSES
  // =========================================================================

  static Future<void> saveExpenses(List<ExpenseModel> expenses, String companyId) async {
    if (!LocalDatabase.isInitialized || expenses.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();

    for (final exp in expenses) {
      batch.insert(
        'local_expenses',
        {
          'id': exp.id,
          'company_id': companyId,
          'expense_code': exp.expenseCode,
          'category_id': exp.categoryId ?? '',
          'category_name': exp.category,
          'supplier_id': exp.supplierId,
          'supplier_name': exp.supplierName,
          'party_id': exp.partyId,
          'payee_name': exp.payeeName,
          'description': exp.description,
          'amount': exp.amount,
          'tax_amount': exp.taxAmount,
          'total': exp.amount + exp.taxAmount,
          'paid_amount': exp.paidAmount,
          'balance_due': exp.balanceDue,
          'status': exp.status,
          'payment_source': exp.paymentSource,
          'funding_source': exp.fundingSource,
          'funded_by_user_id': exp.fundedByUserId,
          'funded_by_party_id': exp.fundedByPartyId,
          'funded_by_label': exp.fundedByLabel,
          'reimbursement_status': exp.reimbursementStatus,
          'reimbursed_amount': exp.reimbursedAmount,
          'expense_date': exp.date.toIso8601String(),
          'due_date': exp.dueDate?.toIso8601String(),
          'created_at': exp.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<void> saveExpense(ExpenseModel expense, String companyId) async {
    await saveExpenses([expense], companyId);
  }

  static Future<List<ExpenseModel>> loadExpenses(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_expenses',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'expense_date DESC',
    );

    return rows.map((r) {
      final src = r['payment_source'] as String? ?? 'BANK';
      final amt = (r['amount'] as num?)?.toDouble() ?? 0.0;
      final tax = (r['tax_amount'] as num?)?.toDouble() ?? 0.0;
      final isCredit = src.toLowerCase() == 'credit';
      final paid = (r['paid_amount'] as num?)?.toDouble() ?? (isCredit ? 0.0 : amt + tax);
      final bal = (r['balance_due'] as num?)?.toDouble() ?? (isCredit ? amt + tax : 0.0);
      final st = (r['status'] as String?) ?? (isCredit ? (bal <= 0.0005 ? 'PAID' : 'UNPAID') : 'PAID');
      final supName = r['supplier_name'] as String?;
      return ExpenseModel(
        id: r['id'] as String,
        expenseCode: r['expense_code'] as String? ?? 'EXP-000',
        categoryId: r['category_id'] as String?,
        category: r['category_name'] as String? ?? 'General Expense',
        supplierId: r['supplier_id'] as String?,
        supplierName: supName,
        partyId: r['party_id'] as String?,
        payeeName: r['payee_name'] as String?,
        description: r['description'] as String? ?? '',
        amount: amt,
        taxAmount: tax,
        paymentSource: src,
        fundingSource: r['funding_source'] as String? ?? src.toUpperCase(),
        fundedByUserId: r['funded_by_user_id'] as String?,
        fundedByPartyId: r['funded_by_party_id'] as String?,
        fundedByLabel: r['funded_by_label'] as String?,
        reimbursementStatus: r['reimbursement_status'] as String?,
        reimbursedAmount: (r['reimbursed_amount'] as num?)?.toDouble() ?? 0.0,
        date: DateTime.tryParse(r['expense_date'] as String? ?? '') ?? DateTime.now(),
        dueDate: r['due_date'] != null ? DateTime.tryParse(r['due_date'] as String) : null,
        paidAmount: paid,
        balanceDue: bal,
        status: st,
        createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ?? DateTime.now(),
        loggedBy: (supName != null && supName.isNotEmpty) ? supName : 'Cashier',
      );
    }).toList();
  }

  // =========================================================================
  // ACCOUNTS (Chart of Accounts Local Cache)
  // =========================================================================

  static Future<void> saveAccounts(
    List<AccountModel> accounts,
    String companyId, {
    bool pruneSeededPlaceholders = true,
  }) async {
    if (!LocalDatabase.isInitialized || accounts.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();

    if (pruneSeededPlaceholders && accounts.any((a) => !a.id.startsWith('std-'))) {
      // Remove synthetic offline placeholder accounts once real server UUIDs arrive.
      batch.delete(
        'local_accounts',
        where: "company_id = ? AND id LIKE 'std-%'",
        whereArgs: [companyId],
      );
    }

    for (final a in accounts) {
      // Prevent duplicate account codes when a locally-created UUID is replaced by a server UUID.
      batch.delete(
        'local_accounts',
        where: 'company_id = ? AND code = ? AND id != ?',
        whereArgs: [companyId, a.code, a.id],
      );
      batch.insert(
        'local_accounts',
        {
          'id': a.id,
          'company_id': companyId,
          'code': a.code,
          'name': a.name,
          'category': a.category,
          'normal_balance': a.normalBalance,
          'is_system': a.isSystem ? 1 : 0,
          'balance': a.currentBalance,
          'created_at': a.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    try {
      await batch.commit(noResult: true);
    } catch (e) {
      if (e.toString().contains('no column named normal_balance')) {
        try {
          await db.execute("ALTER TABLE local_accounts ADD COLUMN normal_balance TEXT NOT NULL DEFAULT 'DEBIT';");
          await db.execute("ALTER TABLE local_accounts ADD COLUMN is_system INTEGER NOT NULL DEFAULT 0;");
          await db.execute("ALTER TABLE local_accounts ADD COLUMN created_at TEXT;");
        } catch (_) {}
        final retryBatch = db.batch();
        if (pruneSeededPlaceholders && accounts.any((a) => !a.id.startsWith('std-'))) {
          retryBatch.delete(
            'local_accounts',
            where: "company_id = ? AND id LIKE 'std-%'",
            whereArgs: [companyId],
          );
        }
        for (final a in accounts) {
          retryBatch.insert(
            'local_accounts',
            {
              'id': a.id,
              'company_id': companyId,
              'code': a.code,
              'name': a.name,
              'category': a.category,
              'normal_balance': a.normalBalance,
              'is_system': a.isSystem ? 1 : 0,
              'balance': a.currentBalance,
              'created_at': a.createdAt.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await retryBatch.commit(noResult: true);
        return;
      }
      rethrow;
    }
  }

  static List<AccountModel> getStandardBahrainAccounts(String companyId) {
    final prefix = companyId.isNotEmpty ? companyId.substring(0, 8.clamp(0, companyId.length)) : '00000000';
    return [
      // Assets (1000 - 1999)
      AccountModel(id: 'std-$prefix-1010', code: '1010', name: 'Cash on Hand', category: 'ASSET', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: true, isActive: true),
      AccountModel(id: 'std-$prefix-1020', code: '1020', name: 'Bank Account (BenefitPay / NBB)', category: 'ASSET', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: true, isActive: true),
      AccountModel(id: 'std-$prefix-1030', code: '1030', name: 'Petty Cash', category: 'ASSET', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: false, isActive: true),
      AccountModel(id: 'std-$prefix-1200', code: '1200', name: 'Accounts Receivable', category: 'ASSET', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: true, isActive: true),
      AccountModel(id: 'std-$prefix-1300', code: '1300', name: 'Merchandise Inventory', category: 'ASSET', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: true, isActive: true),

      // Liabilities (2000 - 2999)
      AccountModel(id: 'std-$prefix-2010', code: '2010', name: 'Accounts Payable', category: 'LIABILITY', normalBalance: 'CREDIT', currentBalance: 0.0, isSystem: true, isActive: true),
      AccountModel(id: 'std-$prefix-2100', code: '2100', name: 'VAT Output Tax (10% Payable to NBR)', category: 'LIABILITY', normalBalance: 'CREDIT', currentBalance: 0.0, isSystem: true, isActive: true),
      AccountModel(id: 'std-$prefix-2110', code: '2110', name: 'VAT Input Tax (Recoverable)', category: 'LIABILITY', normalBalance: 'CREDIT', currentBalance: 0.0, isSystem: true, isActive: true),

      // Equity (3000 - 3999)
      AccountModel(id: 'std-$prefix-3010', code: '3010', name: "Owner's Capital", category: 'EQUITY', normalBalance: 'CREDIT', currentBalance: 0.0, isSystem: true, isActive: true),
      AccountModel(id: 'std-$prefix-3020', code: '3020', name: 'Retained Earnings', category: 'EQUITY', normalBalance: 'CREDIT', currentBalance: 0.0, isSystem: true, isActive: true),

      // Revenue (4000 - 4999)
      AccountModel(id: 'std-$prefix-4010', code: '4010', name: 'Product Sales Revenue', category: 'REVENUE', normalBalance: 'CREDIT', currentBalance: 0.0, isSystem: true, isActive: true),
      AccountModel(id: 'std-$prefix-4020', code: '4020', name: 'Service Revenue', category: 'REVENUE', normalBalance: 'CREDIT', currentBalance: 0.0, isSystem: false, isActive: true),

      // COGS (5000 - 5999)
      AccountModel(id: 'std-$prefix-5010', code: '5010', name: 'Cost of Goods Sold (COGS)', category: 'EXPENSE', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: true, isActive: true),

      // Operating Expenses (6000 - 6999)
      AccountModel(id: 'std-$prefix-6010', code: '6010', name: 'Rent Expense', category: 'EXPENSE', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: false, isActive: true),
      AccountModel(id: 'std-$prefix-6020', code: '6020', name: 'Salaries & Wages', category: 'EXPENSE', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: false, isActive: true),
      AccountModel(id: 'std-$prefix-6030', code: '6030', name: 'Electricity & Water (EWA)', category: 'EXPENSE', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: false, isActive: true),
      AccountModel(id: 'std-$prefix-6040', code: '6040', name: 'Internet & Telecom (Batelco/Zain/stc)', category: 'EXPENSE', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: false, isActive: true),
      AccountModel(id: 'std-$prefix-6050', code: '6050', name: 'Marketing & Advertising', category: 'EXPENSE', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: false, isActive: true),
      AccountModel(id: 'std-$prefix-6060', code: '6060', name: 'General Office Supplies', category: 'EXPENSE', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: false, isActive: true),
      AccountModel(id: 'std-$prefix-6090', code: '6090', name: 'Other Expenses', category: 'EXPENSE', normalBalance: 'DEBIT', currentBalance: 0.0, isSystem: false, isActive: true),
    ];
  }

  static Future<List<AccountModel>> loadAccounts(String companyId) async {
    if (!LocalDatabase.isInitialized || companyId.isEmpty) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_accounts',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'code ASC',
    );

    if (rows.isEmpty) {
      final seeded = getStandardBahrainAccounts(companyId);
      await saveAccounts(seeded, companyId);
      return seeded;
    }

    return rows.map((r) {
      return AccountModel(
        id: r['id'] as String,
        code: r['code'] as String,
        name: r['name'] as String,
        category: r['category'] as String,
        normalBalance: r['normal_balance'] as String? ?? 'DEBIT',
        currentBalance: (r['balance'] as num?)?.toDouble() ?? 0.0,
        isSystem: (r['is_system'] as int? ?? 0) == 1,
        isActive: true,
        createdAt: DateTime.tryParse(r['created_at']?.toString() ?? '') ?? DateTime.now(),
      );
    }).toList();
  }

  // =========================================================================
  // PURCHASES (Purchase Bills Local Cache)
  // =========================================================================

  static Future<void> savePurchases(List<PurchaseBillModel> purchases, String companyId) async {
    if (!LocalDatabase.isInitialized || purchases.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();

    for (final p in purchases) {
      batch.insert(
        'local_purchases',
        {
          'id': p.id,
          'company_id': companyId,
          'bill_number': p.billNumber,
          'supplier_id': p.supplierId,
          'party_id': p.partyId,
          'supplier_name': p.vendorCompany,
          'bill_date': p.billDate.toIso8601String(),
          'due_date': p.dueDate.toIso8601String(),
          'subtotal': p.subtotal,
          'tax_amount': p.taxAmount,
          'total_amount': p.totalAmount,
          'paid_amount': p.paidAmount,
          'credited_amount': p.creditedAmount,
          'status': p.status,
          'notes': p.notes,
          'payment_source': p.paymentSource,
          'funding_source': p.fundingSource,
          'funded_by_user_id': p.fundedByUserId,
          'funded_by_party_id': p.fundedByPartyId,
          'funded_by_label': p.fundedByLabel,
          'reimbursement_status': p.reimbursementStatus,
          'reimbursed_amount': p.reimbursedAmount,
          'category': p.category,
          'items_json': jsonEncode(p.items.map((i) => i.toJson()).toList()),
          'created_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<PurchaseBillModel>> loadPurchases(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_purchases',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'bill_date DESC',
    );

    return rows.map((r) {
      List<PurchaseBillItemModel> items = const [];
      try {
        final rawItems = r['items_json']?.toString();
        if (rawItems != null && rawItems.isNotEmpty) {
          final decoded = jsonDecode(rawItems);
          if (decoded is List) {
            items = decoded.whereType<Map<String, dynamic>>().map(PurchaseBillItemModel.fromJson).toList();
          }
        }
      } catch (_) {}

      return PurchaseBillModel(
        id: r['id'] as String,
        billNumber: r['bill_number'] as String,
        supplierId: r['supplier_id'] as String?,
        partyId: r['party_id'] as String?,
        vendorName: r['supplier_name'] as String? ?? 'Supplier',
        vendorCompany: r['supplier_name'] as String? ?? 'Supplier',
        vendorPhone: '—',
        vendorEmail: '—',
        billDate: DateTime.tryParse(r['bill_date'] as String? ?? '') ?? DateTime.now(),
        dueDate: DateTime.tryParse(r['due_date'] as String? ?? '') ?? DateTime.now(),
        subtotal: (r['subtotal'] as num?)?.toDouble() ?? 0.0,
        taxAmount: (r['tax_amount'] as num?)?.toDouble() ?? 0.0,
        totalAmount: (r['total_amount'] as num?)?.toDouble() ?? 0.0,
        paidAmount: (r['paid_amount'] as num?)?.toDouble() ?? 0.0,
        creditedAmount: (r['credited_amount'] as num?)?.toDouble() ?? 0.0,
        status: r['status'] as String? ?? 'ISSUED',
        paymentSource: r['payment_source'] as String? ?? 'CASH',
        fundingSource: r['funding_source'] as String? ?? r['payment_source'] as String? ?? 'CREDIT',
        fundedByUserId: r['funded_by_user_id'] as String?,
        fundedByPartyId: r['funded_by_party_id'] as String?,
        fundedByLabel: r['funded_by_label'] as String?,
        reimbursementStatus: r['reimbursement_status'] as String?,
        reimbursedAmount: (r['reimbursed_amount'] as num?)?.toDouble() ?? 0.0,
        category: r['category'] as String? ?? 'Stock',
        items: items,
        notes: r['notes'] as String? ?? '',
      );
    }).toList();
  }

  // =========================================================================
  // JOURNAL ENTRIES (General Ledger Snapshot Local Cache)
  // =========================================================================

  static Future<void> saveJournalEntries(
    List<JournalEntryModel> journals,
    String companyId, {
    bool pruneLocalPlaceholders = false,
  }) async {
    if (!LocalDatabase.isInitialized || journals.isEmpty) return;
    final db = LocalDatabase.instance;
    if (pruneLocalPlaceholders) {
      await db.delete(
        'local_journal_entries',
        where: "company_id = ? AND entry_number LIKE 'JE-LOC-%'",
        whereArgs: [companyId],
      );
    }
    final batch = db.batch();

    for (final j in journals) {
      final linesJson = jsonEncode(j.lines.map((l) => {
        'accountId': l.accountId,
        'accountCode': l.accountCode,
        'accountName': l.accountName,
        'debit': l.debit,
        'credit': l.credit,
        'description': l.description,
        if (l.partyId != null) 'partyId': l.partyId,
        if (l.partyName != null) 'partyName': l.partyName,
        if (l.partyLedgerId != null) 'partyLedgerId': l.partyLedgerId,
        if (l.partyLedgerCode != null) 'partyLedgerCode': l.partyLedgerCode,
      }).toList());

      batch.insert(
        'local_journal_entries',
        {
          'id': j.id,
          'company_id': companyId,
          'entry_number': j.referenceNumber,
          'date': j.date.toIso8601String(),
          'description': j.description,
          'reference_type': j.sourceTransaction,
          'reference_id': null,
          'status': j.status,
          'lines_json': linesJson,
          'created_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<JournalEntryModel>> loadJournalEntries(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_journal_entries',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'date DESC',
    );

    return rows.map((r) {
      List<JournalLineModel> lines = [];
      try {
        final decoded = jsonDecode(r['lines_json'] as String? ?? '[]');
        if (decoded is List) {
          lines = decoded.map((l) {
            final m = l as Map<String, dynamic>;
            return JournalLineModel(
              accountId: m['accountId']?.toString() ?? '',
              accountCode: m['accountCode']?.toString() ?? '',
              accountName: m['accountName']?.toString() ?? '',
              debit: (m['debit'] as num?)?.toDouble() ?? 0.0,
              credit: (m['credit'] as num?)?.toDouble() ?? 0.0,
              description: m['description']?.toString() ?? '',
              partyId: m['partyId']?.toString(),
              partyName: m['partyName']?.toString(),
              partyLedgerId: m['partyLedgerId']?.toString(),
              partyLedgerCode: m['partyLedgerCode']?.toString(),
            );
          }).toList();
        }
      } catch (_) {}

      return JournalEntryModel(
        id: r['id'] as String,
        referenceNumber: r['entry_number'] as String,
        date: DateTime.tryParse(r['date'] as String? ?? '') ?? DateTime.now(),
        description: r['description'] as String? ?? '',
        sourceTransaction: r['reference_type'] as String? ?? 'MANUAL',
        status: r['status'] as String? ?? 'POSTED',
        createdBy: 'System',
        lines: lines,
      );
    }).toList();
  }

  // =========================================================================
  // SALES (Sub-5ms Local POS Persistence & Instant Inventory Relief)
  // =========================================================================

  static Future<void> saveSaleRecord({
    required String companyId,
    required String saleId,
    required String receiptNumber,
    required String cashierId,
    String? cashierName,
    String? customerId,
    String? customerName,
    required double subtotal,
    required double taxTotal,
    required double total,
    required String paymentMethod,
    required List<CartItemModel> items,
    String? notes,
    DatabaseExecutor? executor,
  }) async {
    if (!LocalDatabase.isInitialized) return;
    final exec = executor ?? LocalDatabase.instance;

    await exec.insert(
      'local_sales',
      {
        'id': saleId,
        'company_id': companyId,
        'receipt_number': receiptNumber,
        'cashier_id': cashierId,
        'cashier_name': cashierName ?? 'Cashier',
        'customer_id': customerId,
        'customer_name': customerName ?? (customerId != null ? 'Customer' : 'Walk-in Customer'),
        'subtotal': subtotal,
        'tax_total': taxTotal,
        'total': total,
        'payment_method': paymentMethod,
        'status': 'COMPLETED',
        'notes': notes,
        'created_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      final lineTax = double.parse(item.vatAmount.toStringAsFixed(3));
      final lineTotal = double.parse(item.lineTotal.toStringAsFixed(3));
      await exec.insert(
        'local_sale_lines',
        {
          'id': '$saleId-$i',
          'sale_id': saleId,
          'product_id': item.product.id,
          'description': item.product.name,
          'quantity': item.quantity,
          'unit_price': item.product.sellingPrice,
          'tax_rate': item.normalizedTaxRate,
          'tax_amount': lineTax,
          'line_total': lineTotal,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      // Decrement local inventory stock immediately in SQLite
      await exec.rawUpdate(
        'UPDATE local_products SET stock_quantity = MAX(0, stock_quantity - ?) WHERE id = ? AND company_id = ?',
        [item.quantity, item.product.id, companyId],
      );
    }
  }

  static Future<List<Map<String, dynamic>>> loadSales(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_sales',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
      limit: 250,
    );
    // Copy sqflite QueryResultSet rows into a mutable List so callers can prepend offline sales.
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  /// Persists cloud-pulled POS sales into SQLite without overwriting existing lines unnecessarily.
  static Future<void> saveCloudSales(
    List<Map<String, dynamic>> sales,
    String companyId,
  ) async {
    if (!LocalDatabase.isInitialized || sales.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final s in sales) {
      final cust = s['customer'] is Map ? s['customer'] as Map<String, dynamic> : null;
      batch.insert(
        'local_sales',
        {
          'id': s['id']?.toString() ?? '',
          'company_id': companyId,
          'receipt_number': s['receiptNumber']?.toString() ?? s['saleNumber']?.toString() ?? '',
          'cashier_id': s['cashierId']?.toString() ?? '',
          'cashier_name': s['cashierName']?.toString() ?? 'Staff',
          'customer_id': s['customerId']?.toString() ?? cust?['id']?.toString(),
          'customer_name': cust?['name']?.toString() ?? s['customerName']?.toString() ?? 'Walk-in Customer',
          'subtotal': s['subtotal'] is num ? (s['subtotal'] as num).toDouble() : double.tryParse(s['subtotal']?.toString() ?? '') ?? 0.0,
          'tax_total': s['taxTotal'] is num ? (s['taxTotal'] as num).toDouble() : double.tryParse(s['taxTotal']?.toString() ?? '') ?? 0.0,
          'total': s['total'] is num ? (s['total'] as num).toDouble() : double.tryParse(s['total']?.toString() ?? '') ?? 0.0,
          'payment_method': s['paymentMethod']?.toString() ?? 'CASH',
          'status': s['status']?.toString() ?? 'COMPLETED',
          'notes': s['notes']?.toString(),
          'created_at': s['createdAt']?.toString() ?? DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  // =========================================================================
  // DOCUMENT SEQUENCING (Zero Collision Between Offline Registers)
  // =========================================================================

  /// Computes next collision-free receipt number prefixed with register ID.
  static Future<String> generateNextReceiptNumber(String companyId, {String registerPrefix = 'R1'}) async {
    if (!LocalDatabase.isInitialized) {
      return 'REC-$registerPrefix-2026-${(DateTime.now().millisecondsSinceEpoch % 10000).toString().padLeft(4, '0')}';
    }
    final db = LocalDatabase.instance;
    final res = await db.rawQuery(
      "SELECT COUNT(*) as count FROM local_sales WHERE company_id = ?",
      [companyId],
    );
    final count = ((res.first['count'] as num?)?.toInt() ?? 0) + 1;
    final year = DateTime.now().year;
    return 'REC-$registerPrefix-$year-${count.toString().padLeft(4, '0')}';
  }

  /// Computes next collision-free invoice number prefixed with register ID.
  static Future<String> generateNextInvoiceNumber(String companyId, {String registerPrefix = 'R1'}) async {
    if (!LocalDatabase.isInitialized) {
      return 'INV-$registerPrefix-2026-${(DateTime.now().millisecondsSinceEpoch % 10000).toString().padLeft(4, '0')}';
    }
    final db = LocalDatabase.instance;
    final res = await db.rawQuery(
      "SELECT COUNT(*) as count FROM local_invoices WHERE company_id = ?",
      [companyId],
    );
    final count = ((res.first['count'] as num?)?.toInt() ?? 0) + 1;
    final year = DateTime.now().year;
    return 'INV-$registerPrefix-$year-${count.toString().padLeft(4, '0')}';
  }

  // =========================================================================
  // CREDIT NOTES & VENDOR CREDITS (Phase 2 SQLite Snapshot Cache)
  // =========================================================================

  static Future<void> saveCreditNotes(List<CreditNoteModel> notes, String companyId) async {
    if (!LocalDatabase.isInitialized || notes.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();

    for (final cn in notes) {
      batch.insert(
        'local_credit_notes',
        {
          'id': cn.id,
          'company_id': companyId,
          'credit_note_number': cn.creditNoteNumber,
          'invoice_id': cn.invoiceId,
          'invoice_number': cn.invoiceNumber,
          'customer_id': cn.customerId,
          'customer_name': cn.customerName,
          'issue_date': cn.issueDate.toIso8601String(),
          'reason': cn.reason,
          'notes': cn.notes,
          'template_family': cn.templateFamily,
          'subtotal': cn.subtotal,
          'tax_amount': cn.taxAmount,
          'total_amount': cn.totalAmount,
          'applied_amount': cn.appliedAmount,
          'restock_items': cn.restockItems ? 1 : 0,
          'status': cn.status,
          'items_json': jsonEncode(cn.items.map((i) => i.toJson()).toList()),
          'created_at': cn.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<CreditNoteModel>> loadCreditNotes(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_credit_notes',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );

    return rows.map((r) {
      List<CreditNoteItemModel> items = [];
      try {
        final decoded = jsonDecode(r['items_json'] as String? ?? '[]');
        if (decoded is List) {
          items = decoded.whereType<Map<String, dynamic>>().map(CreditNoteItemModel.fromJson).toList();
        }
      } catch (_) {}

      return CreditNoteModel(
        id: r['id'] as String,
        creditNoteNumber: r['credit_note_number'] as String,
        invoiceId: r['invoice_id'] as String?,
        invoiceNumber: r['invoice_number'] as String?,
        customerId: r['customer_id'] as String?,
        customerName: r['customer_name'] as String? ?? 'Walk-in Customer',
        issueDate: DateTime.tryParse(r['issue_date'] as String? ?? '') ?? DateTime.now(),
        reason: r['reason'] as String?,
        notes: r['notes'] as String?,
        templateFamily: r['template_family'] as String? ?? 'APEX_MODERN',
        subtotal: (r['subtotal'] as num?)?.toDouble() ?? 0.0,
        taxAmount: (r['tax_amount'] as num?)?.toDouble() ?? 0.0,
        totalAmount: (r['total_amount'] as num?)?.toDouble() ?? 0.0,
        appliedAmount: (r['applied_amount'] as num?)?.toDouble() ?? 0.0,
        restockItems: (r['restock_items'] as int?) == 1,
        status: r['status'] as String? ?? 'ISSUED',
        items: items,
        createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ?? DateTime.now(),
      );
    }).toList();
  }

  static Future<void> saveVendorCredits(List<VendorCreditModel> credits, String companyId) async {
    if (!LocalDatabase.isInitialized || credits.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();

    for (final vc in credits) {
      batch.insert(
        'local_vendor_credits',
        {
          'id': vc.id,
          'company_id': companyId,
          'credit_number': vc.creditNumber,
          'bill_id': vc.billId,
          'bill_number': vc.billNumber,
          'supplier_id': vc.supplierId,
          'supplier_name': vc.supplierName,
          'issue_date': vc.issueDate.toIso8601String(),
          'reason': vc.reason,
          'notes': vc.notes,
          'subtotal': vc.subtotal,
          'tax_amount': vc.taxAmount,
          'total_amount': vc.totalAmount,
          'applied_amount': vc.appliedAmount,
          'reduce_stock': vc.reduceStock ? 1 : 0,
          'status': vc.status,
          'items_json': jsonEncode(vc.items.map((i) => i.toJson()).toList()),
          'created_at': vc.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<VendorCreditModel>> loadVendorCredits(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_vendor_credits',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );

    return rows.map((r) {
      List<VendorCreditItemModel> items = [];
      try {
        final decoded = jsonDecode(r['items_json'] as String? ?? '[]');
        if (decoded is List) {
          items = decoded.whereType<Map<String, dynamic>>().map(VendorCreditItemModel.fromJson).toList();
        }
      } catch (_) {}

      return VendorCreditModel(
        id: r['id'] as String,
        creditNumber: r['credit_number'] as String,
        billId: r['bill_id'] as String?,
        billNumber: r['bill_number'] as String?,
        supplierId: r['supplier_id'] as String? ?? '',
        supplierName: r['supplier_name'] as String? ?? 'Supplier',
        issueDate: DateTime.tryParse(r['issue_date'] as String? ?? '') ?? DateTime.now(),
        reason: r['reason'] as String?,
        notes: r['notes'] as String?,
        subtotal: (r['subtotal'] as num?)?.toDouble() ?? 0.0,
        taxAmount: (r['tax_amount'] as num?)?.toDouble() ?? 0.0,
        totalAmount: (r['total_amount'] as num?)?.toDouble() ?? 0.0,
        appliedAmount: (r['applied_amount'] as num?)?.toDouble() ?? 0.0,
        reduceStock: (r['reduce_stock'] as int?) == 1,
        status: r['status'] as String? ?? 'OPEN',
        items: items,
        createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ?? DateTime.now(),
      );
    }).toList();
  }

  // =========================================================================
  // ESTIMATES & PURCHASE ORDERS (Phase 3 SQLite Snapshot Cache)
  // =========================================================================

  static Future<void> saveEstimates(List<EstimateModel> estimates, String companyId) async {
    if (!LocalDatabase.isInitialized || estimates.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final est in estimates) {
      batch.insert(
        'local_estimates',
        {
          'id': est.id,
          'company_id': companyId,
          'estimate_number': est.estimateNumber,
          'customer_id': est.customerId,
          'customer_name': est.customerName,
          'status': est.status,
          'json_data': jsonEncode(est.toJson()),
          'created_at': est.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<EstimateModel>> loadEstimates(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_estimates',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );
    return rows.map((r) {
      try {
        final decoded = jsonDecode(r['json_data'] as String? ?? '{}');
        if (decoded is Map<String, dynamic>) {
          return EstimateModel.fromJson(decoded);
        }
      } catch (_) {}
      return EstimateModel(
        id: r['id'] as String,
        estimateNumber: r['estimate_number'] as String? ?? '',
        customerId: r['customer_id'] as String?,
        customerName: r['customer_name'] as String? ?? 'Walk-in Customer',
        issueDate: DateTime.now(),
        expiryDate: DateTime.now(),
        subtotal: 0,
        taxAmount: 0,
        totalAmount: 0,
        status: r['status'] as String? ?? 'DRAFT',
      );
    }).toList();
  }

  static Future<void> savePurchaseOrders(List<PurchaseOrderModel> orders, String companyId) async {
    if (!LocalDatabase.isInitialized || orders.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final po in orders) {
      batch.insert(
        'local_purchase_orders',
        {
          'id': po.id,
          'company_id': companyId,
          'po_number': po.poNumber,
          'supplier_id': po.supplierId,
          'supplier_name': po.supplierName,
          'status': po.status,
          'json_data': jsonEncode(po.toJson()),
          'created_at': po.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<PurchaseOrderModel>> loadPurchaseOrders(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_purchase_orders',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );
    return rows.map((r) {
      try {
        final decoded = jsonDecode(r['json_data'] as String? ?? '{}');
        if (decoded is Map<String, dynamic>) {
          return PurchaseOrderModel.fromJson(decoded);
        }
      } catch (_) {}
      return PurchaseOrderModel(
        id: r['id'] as String,
        poNumber: r['po_number'] as String? ?? '',
        supplierId: r['supplier_id'] as String? ?? '',
        supplierName: r['supplier_name'] as String? ?? 'Supplier',
        orderDate: DateTime.now(),
        subtotal: 0,
        taxAmount: 0,
        totalAmount: 0,
        status: r['status'] as String? ?? 'DRAFT',
      );
    }).toList();
  }

  // =========================================================================
  // VOUCHERS (RV/PV) & DELIVERY NOTES (Phase 4 SQLite Snapshot Cache)
  // =========================================================================

  static Future<void> saveReceiptVouchers(List<ReceiptVoucherModel> items, String companyId) async {
    if (!LocalDatabase.isInitialized || items.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final v in items) {
      batch.insert(
        'local_receipt_vouchers',
        {
          'id': v.id,
          'company_id': companyId,
          'voucher_number': v.voucherNumber,
          'json_data': jsonEncode(v.toJson()),
          'created_at': v.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<ReceiptVoucherModel>> loadReceiptVouchers(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_receipt_vouchers',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );
    return rows
        .map((r) {
          try {
            final d = jsonDecode(r['json_data'] as String? ?? '{}');
            if (d is Map<String, dynamic>) return ReceiptVoucherModel.fromJson(d);
          } catch (_) {}
          return null;
        })
        .whereType<ReceiptVoucherModel>()
        .toList();
  }

  static Future<void> savePaymentVouchers(List<PaymentVoucherModel> items, String companyId) async {
    if (!LocalDatabase.isInitialized || items.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final v in items) {
      batch.insert(
        'local_payment_vouchers',
        {
          'id': v.id,
          'company_id': companyId,
          'voucher_number': v.voucherNumber,
          'json_data': jsonEncode(v.toJson()),
          'created_at': v.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<PaymentVoucherModel>> loadPaymentVouchers(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_payment_vouchers',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );
    return rows
        .map((r) {
          try {
            final d = jsonDecode(r['json_data'] as String? ?? '{}');
            if (d is Map<String, dynamic>) return PaymentVoucherModel.fromJson(d);
          } catch (_) {}
          return null;
        })
        .whereType<PaymentVoucherModel>()
        .toList();
  }

  static Future<void> saveDeliveryNotes(List<DeliveryNoteModel> items, String companyId) async {
    if (!LocalDatabase.isInitialized || items.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final dn in items) {
      batch.insert(
        'local_delivery_notes',
        {
          'id': dn.id,
          'company_id': companyId,
          'dn_number': dn.dnNumber,
          'json_data': jsonEncode(dn.toJson()),
          'created_at': dn.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<DeliveryNoteModel>> loadDeliveryNotes(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_delivery_notes',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );
    return rows
        .map((r) {
          try {
            final d = jsonDecode(r['json_data'] as String? ?? '{}');
            if (d is Map<String, dynamic>) return DeliveryNoteModel.fromJson(d);
          } catch (_) {}
          return null;
        })
        .whereType<DeliveryNoteModel>()
        .toList();
  }

  // =========================================================================
  // BANK RECONCILIATION ENGINE (Phase 5 SQLite Snapshot Cache)
  // =========================================================================

  static Future<void> saveBankReconciliations(List<BankReconciliationModel> items, String companyId) async {
    if (!LocalDatabase.isInitialized || items.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final rec in items) {
      batch.insert(
        'local_bank_reconciliations',
        {
          'id': rec.id,
          'company_id': companyId,
          'reconciliation_number': rec.reconciliationNumber,
          'status': rec.status,
          'json_data': jsonEncode(rec.toJson()),
          'created_at': rec.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<BankReconciliationModel>> loadBankReconciliations(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_bank_reconciliations',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );
    return rows
        .map((r) {
          try {
            final d = jsonDecode(r['json_data'] as String? ?? '{}');
            if (d is Map<String, dynamic>) return BankReconciliationModel.fromJson(d);
          } catch (_) {}
          return null;
        })
        .whereType<BankReconciliationModel>()
        .toList();
  }

  // =========================================================================
  // TEAM, RBAC, AUDIT LOGS & EXPENSE CONFIG (Complete Local DB Coverage)
  // =========================================================================

  static Future<void> saveMembers(
    List<MemberModel> items,
    String companyId, {
    bool pruneMissing = false,
  }) async {
    if (!LocalDatabase.isInitialized) return;
    final db = LocalDatabase.instance;
    if (pruneMissing) {
      final keepIds = items.map((m) => m.id).where((id) => id.isNotEmpty).toSet();
      if (keepIds.isEmpty) {
        await db.delete('local_members', where: 'company_id = ?', whereArgs: [companyId]);
      } else {
        final placeholders = List.filled(keepIds.length, '?').join(',');
        await db.delete(
          'local_members',
          where: 'company_id = ? AND (id = \'\' OR id NOT IN ($placeholders))',
          whereArgs: [companyId, ...keepIds],
        );
      }
    }
    if (items.isEmpty) return;
    final batch = db.batch();
    for (final m in items) {
      batch.insert(
        'local_members',
        {
          'id': m.id,
          'company_id': companyId,
          'name': m.name,
          'json_data': jsonEncode(m.toJson()),
          'created_at': m.joinedDate.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<MemberModel>> loadMembers(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_members',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );
    return rows
        .map((r) {
          try {
            final d = jsonDecode(r['json_data'] as String? ?? '{}');
            if (d is Map<String, dynamic>) return MemberModel.fromJson(d);
          } catch (_) {}
          return null;
        })
        .whereType<MemberModel>()
        .toList();
  }

  static Future<void> saveRoles(List<RoleModel> items, String companyId) async {
    if (!LocalDatabase.isInitialized || items.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final r in items) {
      batch.insert(
        'local_roles',
        {
          'id': r.id,
          'company_id': companyId,
          'name': r.name,
          'json_data': jsonEncode(r.toJson()),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<RoleModel>> loadRoles(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_roles',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'name ASC',
    );
    return rows
        .map((r) {
          try {
            final d = jsonDecode(r['json_data'] as String? ?? '{}');
            if (d is Map<String, dynamic>) return RoleModel.fromJson(d);
          } catch (_) {}
          return null;
        })
        .whereType<RoleModel>()
        .toList();
  }

  static Future<void> saveActivityLogs(List<ActivityLogModel> items, String companyId) async {
    if (!LocalDatabase.isInitialized || items.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final log in items) {
      batch.insert(
        'local_activity_logs',
        {
          'id': log.id,
          'company_id': companyId,
          'timestamp': log.timestamp.toIso8601String(),
          'json_data': jsonEncode(log.toJson()),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<ActivityLogModel>> loadActivityLogs(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_activity_logs',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'timestamp DESC',
      limit: 250,
    );
    return rows
        .map((r) {
          try {
            final d = jsonDecode(r['json_data'] as String? ?? '{}');
            if (d is Map<String, dynamic>) return ActivityLogModel.fromJson(d);
          } catch (_) {}
          return null;
        })
        .whereType<ActivityLogModel>()
        .toList();
  }

  static Future<void> saveExpenseCategories(List<ExpenseCategoryModel> items, String companyId) async {
    if (!LocalDatabase.isInitialized || items.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final c in items) {
      batch.insert(
        'local_expense_categories',
        {
          'id': c.id,
          'company_id': companyId,
          'name': c.name,
          'json_data': jsonEncode(c.toJson()),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<ExpenseCategoryModel>> loadExpenseCategories(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_expense_categories',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'name ASC',
    );
    return rows
        .map((r) {
          try {
            final d = jsonDecode(r['json_data'] as String? ?? '{}');
            if (d is Map<String, dynamic>) return ExpenseCategoryModel.fromJson(d);
          } catch (_) {}
          return null;
        })
        .whereType<ExpenseCategoryModel>()
        .toList();
  }

  static Future<void> saveRecurringExpenses(List<RecurringExpenseModel> items, String companyId) async {
    if (!LocalDatabase.isInitialized || items.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final r in items) {
      batch.insert(
        'local_recurring_expenses',
        {
          'id': r.id,
          'company_id': companyId,
          'title': r.title,
          'json_data': jsonEncode(r.toJson()),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<RecurringExpenseModel>> loadRecurringExpenses(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_recurring_expenses',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'title ASC',
    );
    return rows
        .map((r) {
          try {
            final d = jsonDecode(r['json_data'] as String? ?? '{}');
            if (d is Map<String, dynamic>) return RecurringExpenseModel.fromJson(d);
          } catch (_) {}
          return null;
        })
        .whereType<RecurringExpenseModel>()
        .toList();
  }

  // =========================================================================
  // MONTH-1 ONBOARDING RULES & IMPORT BATCHES
  // =========================================================================

  static Future<void> saveCategorizationRules(List<CategorizationRuleModel> rules, String companyId) async {
    if (!LocalDatabase.isInitialized || rules.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final rule in rules) {
      batch.insert(
        'local_categorization_rules',
        {
          'id': rule.id,
          'company_id': companyId,
          'keyword': rule.keyword,
          'account_code': rule.accountCode,
          'account_name': rule.accountName,
          'category_name': rule.categoryName,
          'vat_rate': rule.vatRate,
          'created_at': rule.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<CategorizationRuleModel>> loadCategorizationRules(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_categorization_rules',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );
    return rows.map((r) {
      return CategorizationRuleModel(
        id: r['id'] as String,
        keyword: r['keyword'] as String? ?? '',
        accountCode: r['account_code'] as String? ?? '6090',
        accountName: r['account_name'] as String? ?? 'Other Expenses',
        categoryName: r['category_name'] as String? ?? 'Operating Expense',
        vatRate: (r['vat_rate'] as num?)?.toDouble() ?? 0.10,
        createdAt: DateTime.tryParse(r['created_at']?.toString() ?? ''),
      );
    }).toList();
  }

  static Future<void> deleteCategorizationRule(String id, String companyId) async {
    if (!LocalDatabase.isInitialized) return;
    final db = LocalDatabase.instance;
    await db.delete(
      'local_categorization_rules',
      where: 'id = ? AND company_id = ?',
      whereArgs: [id, companyId],
    );
  }

  static Future<void> saveImportBatches(List<ImportBatchModel> batches, String companyId) async {
    if (!LocalDatabase.isInitialized || batches.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    for (final b in batches) {
      batch.insert(
        'local_import_batches',
        {
          'id': b.id,
          'company_id': companyId,
          'batch_type': b.batchType,
          'cut_off_date': b.cutOffDate,
          'summary': b.summary,
          'status': b.status,
          'created_ids_json': jsonEncode(b.createdIds),
          'created_at': b.createdAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<ImportBatchModel>> loadImportBatches(String companyId) async {
    if (!LocalDatabase.isInitialized) return [];
    final db = LocalDatabase.instance;
    final rows = await db.query(
      'local_import_batches',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'created_at DESC',
    );
    return rows.map((r) {
      List<String> ids = const [];
      try {
        final decoded = jsonDecode(r['created_ids_json']?.toString() ?? '[]');
        if (decoded is List) ids = decoded.map((e) => e.toString()).toList();
      } catch (_) {}
      return ImportBatchModel(
        id: r['id'] as String,
        batchType: r['batch_type'] as String? ?? 'TRIAL_BALANCE',
        cutOffDate: r['cut_off_date'] as String? ?? '',
        summary: r['summary'] as String? ?? '',
        status: r['status'] as String? ?? 'COMMITTED',
        createdIds: ids,
        createdAt: DateTime.tryParse(r['created_at']?.toString() ?? ''),
      );
    }).toList();
  }

  static Future<void> deleteExpenseById(String expenseId, String companyId) async {
    if (!LocalDatabase.isInitialized) return;
    await LocalDatabase.instance.delete(
      'local_expenses',
      where: 'id = ? AND company_id = ?',
      whereArgs: [expenseId, companyId],
    );
  }

  static Future<void> deleteBankReconciliation(String id, String companyId) async {
    if (!LocalDatabase.isInitialized) return;
    await LocalDatabase.instance.delete(
      'local_bank_reconciliations',
      where: 'id = ? AND company_id = ?',
      whereArgs: [id, companyId],
    );
  }

  static Future<void> saveCachedReceipt({
    required String movementId,
    required String companyId,
    String? fileName,
    required String fileData,
  }) async {
    if (!LocalDatabase.isInitialized || movementId.isEmpty || fileData.isEmpty) return;
    await LocalDatabase.instance.insert(
      'local_receipt_cache',
      {
        'movement_id': movementId,
        'company_id': companyId,
        'file_name': fileName ?? 'receipt',
        'file_data': fileData,
        'cached_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<({String? fileName, String? fileData})?> loadCachedReceipt(
    String movementId,
    String companyId,
  ) async {
    if (!LocalDatabase.isInitialized || movementId.isEmpty) return null;
    final rows = await LocalDatabase.instance.query(
      'local_receipt_cache',
      where: 'movement_id = ? AND company_id = ?',
      whereArgs: [movementId, companyId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    final data = r['file_data']?.toString();
    if (data == null || data.isEmpty) return null;
    return (fileName: r['file_name']?.toString(), fileData: data);
  }

  // =========================================================================
  // PARTIES & ACCOUNT HIERARCHY CACHE
  // =========================================================================

  static Future<void> saveParties(List<PartyModel> parties, String companyId) async {
    if (!LocalDatabase.isInitialized || companyId.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();
    batch.delete('local_parties', where: 'company_id = ?', whereArgs: [companyId]);
    final nowIso = DateTime.now().toIso8601String();
    for (final p in parties) {
      batch.insert(
        'local_parties',
        {
          'id': p.id,
          'company_id': companyId,
          'name': p.name,
          'party_type': p.partyType,
          'json_data': jsonEncode(p.toJson()),
          'updated_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<List<PartyModel>> loadParties(String companyId) async {
    if (!LocalDatabase.isInitialized || companyId.isEmpty) return [];
    final rows = await LocalDatabase.instance.query(
      'local_parties',
      where: 'company_id = ?',
      whereArgs: [companyId],
      orderBy: 'name ASC',
    );
    final out = <PartyModel>[];
    for (final r in rows) {
      try {
        final raw = jsonDecode(r['json_data'].toString());
        if (raw is Map<String, dynamic>) out.add(PartyModel.fromJson(raw));
      } catch (_) {}
    }
    return out;
  }

  static Future<void> saveAccountHierarchy(AccountHierarchyTreeModel tree, String companyId) async {
    if (!LocalDatabase.isInitialized || companyId.isEmpty) return;
    await LocalDatabase.instance.insert(
      'local_account_groups',
      {
        'id': 'hierarchy_$companyId',
        'company_id': companyId,
        'json_data': jsonEncode(tree.toJson()),
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<AccountHierarchyTreeModel?> loadAccountHierarchy(String companyId) async {
    if (!LocalDatabase.isInitialized || companyId.isEmpty) return null;
    final rows = await LocalDatabase.instance.query(
      'local_account_groups',
      where: 'id = ? AND company_id = ?',
      whereArgs: ['hierarchy_$companyId', companyId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    try {
      final raw = jsonDecode(rows.first['json_data'].toString());
      if (raw is Map<String, dynamic>) return AccountHierarchyTreeModel.fromJson(raw);
    } catch (_) {}
    return null;
  }
}
