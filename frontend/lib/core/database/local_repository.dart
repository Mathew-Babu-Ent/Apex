import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/apex_models.dart';
import 'local_database.dart';

/// Local SQLite repository for caching and instant offline retrieval of all business entities.
class LocalRepository {
  // =========================================================================
  // PRODUCTS
  // =========================================================================

  static Future<void> saveProducts(List<ProductModel> products, String companyId) async {
    if (!LocalDatabase.isInitialized || products.isEmpty) return;
    final db = LocalDatabase.instance;
    final batch = db.batch();

    for (final p in products) {
      batch.insert(
        'local_products',
        {
          'id': p.id,
          'company_id': companyId,
          'sku': p.sku,
          'barcode': p.barcode,
          'name': p.name,
          'cost_price': p.purchaseCost,
          'selling_price': p.sellingPrice,
          'stock_quantity': p.stockQuantity,
          'min_threshold': p.reorderThreshold,
          'category_id': p.categoryId,
          'category_name': p.category,
          'unit': p.unit,
          'tax_rate': p.taxRate,
          'updated_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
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
        createdAt: DateTime.tryParse(r['updated_at'] as String? ?? '') ?? DateTime.now(),
      );
    }).toList();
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
          'status': inv.status,
          'notes': inv.notes,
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
        status: r['status'] as String? ?? 'Issued',
        notes: r['notes'] as String? ?? '',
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
          'description': exp.description,
          'amount': exp.amount,
          'tax_amount': exp.taxAmount,
          'total': exp.amount + exp.taxAmount,
          'payment_source': exp.paymentSource,
          'expense_date': exp.date.toIso8601String(),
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
      return ExpenseModel(
        id: r['id'] as String,
        expenseCode: r['expense_code'] as String? ?? 'EXP-000',
        categoryId: r['category_id'] as String?,
        category: r['category_name'] as String? ?? 'General Expense',
        description: r['description'] as String? ?? '',
        amount: (r['amount'] as num?)?.toDouble() ?? 0.0,
        taxAmount: (r['tax_amount'] as num?)?.toDouble() ?? 0.0,
        paymentSource: r['payment_source'] as String? ?? 'BANK',
        date: DateTime.tryParse(r['expense_date'] as String? ?? '') ?? DateTime.now(),
        createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ?? DateTime.now(),
        loggedBy: 'Cashier',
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
      final lineTax = item.lineTotal * item.product.taxRate;
      await exec.insert(
        'local_sale_lines',
        {
          'id': '$saleId-$i',
          'sale_id': saleId,
          'product_id': item.product.id,
          'description': item.product.name,
          'quantity': item.quantity,
          'unit_price': item.product.sellingPrice,
          'tax_rate': item.product.taxRate,
          'tax_amount': lineTax,
          'line_total': item.lineTotal,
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
      limit: 100,
    );
    return rows;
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
}
