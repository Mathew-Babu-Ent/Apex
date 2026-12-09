import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Embedded SQLite database manager for Apex V1.1.0 Offline-First Engine.
/// Provides sub-millisecond local reads/writes, WAL concurrency, and atomic outbox commits.
class LocalDatabase {
  static Database? _db;
  static bool _ffiInitialized = false;

  /// Returns the singleton local database instance.
  static Database get instance {
    if (_db == null) {
      throw StateError('LocalDatabase has not been initialized. Call LocalDatabase.init() first.');
    }
    return _db!;
  }

  /// Check whether the database has been initialized.
  static bool get isInitialized => _db != null;

  /// Initializes SQLite FFI and creates/migrates schema tables.
  static Future<Database> init({String? inMemoryPath, String? dbFilePath}) async {
    if (_db != null && _db!.isOpen) {
      return _db!;
    }

    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      if (!_ffiInitialized) {
        sqfliteFfiInit();
        _ffiInitialized = true;
      }
      databaseFactory = databaseFactoryFfi;
    }

    String dbPath;
    if (inMemoryPath != null) {
      dbPath = inMemoryPath;
    } else if (dbFilePath != null && dbFilePath.isNotEmpty) {
      final parent = Directory(p.dirname(dbFilePath));
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      dbPath = dbFilePath;
    } else {
      final appSupportDir = await getApplicationSupportDirectory();
      final dbDir = Directory(p.join(appSupportDir.path, 'Apex', 'database'));
      if (!await dbDir.exists()) {
        await dbDir.create(recursive: true);
      }
      dbPath = p.join(dbDir.path, 'apex_local.db');
    }

    _db = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) async {
          // Enable WAL (Write-Ahead Logging) mode and foreign keys for high-speed concurrent I/O
          await db.execute('PRAGMA journal_mode = WAL;');
          await db.execute('PRAGMA synchronous = NORMAL;');
          await db.execute('PRAGMA foreign_keys = ON;');
        },
        onCreate: (db, version) async {
          await _createSchemaTables(db);
        },
        onOpen: (db) async {
          await _createSchemaTables(db);
          // Safe non-destructive column migrations for existing databases
          for (final col in ['description', 'specifications']) {
            try {
              await db.execute('ALTER TABLE local_products ADD COLUMN $col TEXT;');
            } catch (_) {}
          }
          for (final col in [
            'order_number',
            'subject',
            'payment_terms',
            'template_family',
            'customer_notes',
            'terms_and_conditions',
            'lines_json',
          ]) {
            try {
              await db.execute('ALTER TABLE local_invoices ADD COLUMN $col TEXT;');
            } catch (_) {}
          }
          try {
            await db.execute('ALTER TABLE local_invoices ADD COLUMN is_tax_inclusive INTEGER NOT NULL DEFAULT 0;');
          } catch (_) {}
          for (final tbl in ['local_invoices', 'local_purchases']) {
            try {
              await db.execute('ALTER TABLE $tbl ADD COLUMN credited_amount REAL NOT NULL DEFAULT 0.0;');
            } catch (_) {}
          }
          for (final col in ['supplier_id', 'supplier_name', 'due_date']) {
            try {
              await db.execute('ALTER TABLE local_expenses ADD COLUMN $col TEXT;');
            } catch (_) {}
          }
          for (final col in ['paid_amount', 'balance_due']) {
            try {
              await db.execute('ALTER TABLE local_expenses ADD COLUMN $col REAL NOT NULL DEFAULT 0.0;');
            } catch (_) {}
          }
          try {
            await db.execute("ALTER TABLE local_expenses ADD COLUMN status TEXT NOT NULL DEFAULT 'PAID';");
          } catch (_) {}
          for (final col in ['payee_name', 'party_id', 'funding_source', 'funded_by_user_id', 'funded_by_party_id', 'funded_by_label', 'reimbursement_status']) {
            try {
              await db.execute('ALTER TABLE local_expenses ADD COLUMN $col TEXT;');
            } catch (_) {}
          }
          try {
            await db.execute('ALTER TABLE local_expenses ADD COLUMN reimbursed_amount REAL NOT NULL DEFAULT 0.0;');
          } catch (_) {}
          for (final col in ['party_id', 'funding_source', 'funded_by_user_id', 'funded_by_party_id', 'funded_by_label', 'reimbursement_status']) {
            try {
              await db.execute('ALTER TABLE local_purchases ADD COLUMN $col TEXT;');
            } catch (_) {}
          }
          try {
            await db.execute('ALTER TABLE local_purchases ADD COLUMN reimbursed_amount REAL NOT NULL DEFAULT 0.0;');
          } catch (_) {}
          for (final stmt in [
            'ALTER TABLE local_products ADD COLUMN created_at TEXT;',
            'ALTER TABLE local_accounts ADD COLUMN created_at TEXT;',
            'ALTER TABLE local_accounts ADD COLUMN normal_balance TEXT NOT NULL DEFAULT \'DEBIT\';',
            'ALTER TABLE local_accounts ADD COLUMN is_system INTEGER NOT NULL DEFAULT 0;',
            'ALTER TABLE local_purchases ADD COLUMN items_json TEXT;',
            'ALTER TABLE local_purchases ADD COLUMN payment_source TEXT;',
            'ALTER TABLE local_purchases ADD COLUMN category TEXT;',
          ]) {
            try {
              await db.execute(stmt);
            } catch (_) {}
          }
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS local_receipt_cache (
                movement_id TEXT PRIMARY KEY,
                company_id TEXT NOT NULL,
                file_name TEXT,
                file_data TEXT NOT NULL,
                cached_at TEXT NOT NULL
              );
            ''');
          } catch (_) {}
        },
      ),
    );

    return _db!;
  }

  /// Closes database connection (used during cleanup or tests).
  static Future<void> close() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
      _db = null;
    }
  }

  /// Creates all local tables for POS, Inventory, Finance, and Outbox Sync.
  static Future<void> _createSchemaTables(Database db) async {
    final batch = db.batch();

    // 1. Local Products
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_products (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        sku TEXT NOT NULL,
        barcode TEXT,
        name TEXT NOT NULL,
        cost_price REAL NOT NULL DEFAULT 0.0,
        selling_price REAL NOT NULL DEFAULT 0.0,
        stock_quantity INTEGER NOT NULL DEFAULT 0,
        min_threshold INTEGER NOT NULL DEFAULT 5,
        category_id TEXT,
        category_name TEXT,
        unit TEXT NOT NULL DEFAULT 'pcs',
        tax_rate REAL NOT NULL DEFAULT 0.10,
        updated_at TEXT NOT NULL
      );
    ''');

    // 2. Local Categories
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_categories (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        name TEXT NOT NULL,
        color_hex TEXT,
        updated_at TEXT NOT NULL
      );
    ''');

    // 2b. Local Suppliers & Stock Movements
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_suppliers (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        name TEXT NOT NULL,
        contact_person TEXT,
        email TEXT,
        phone TEXT,
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_stock_movements (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        movement_type TEXT NOT NULL,
        quantity INTEGER NOT NULL DEFAULT 0,
        date TEXT NOT NULL,
        json_data TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');

    // 3. Local Customers
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_customers (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        name TEXT NOT NULL,
        phone TEXT,
        email TEXT,
        category TEXT NOT NULL DEFAULT 'REGULAR',
        cr_number TEXT,
        vat_number TEXT,
        receivables_balance REAL NOT NULL DEFAULT 0.0,
        payables_balance REAL NOT NULL DEFAULT 0.0,
        updated_at TEXT NOT NULL
      );
    ''');

    // 4. Local Sales
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_sales (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        receipt_number TEXT NOT NULL,
        cashier_id TEXT NOT NULL,
        cashier_name TEXT,
        customer_id TEXT,
        customer_name TEXT,
        subtotal REAL NOT NULL,
        tax_total REAL NOT NULL,
        total REAL NOT NULL,
        payment_method TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'COMPLETED',
        notes TEXT,
        created_at TEXT NOT NULL
      );
    ''');

    // 5. Local Sale Lines
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_sale_lines (
        id TEXT PRIMARY KEY,
        sale_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        description TEXT NOT NULL,
        quantity INTEGER NOT NULL,
        unit_price REAL NOT NULL,
        tax_rate REAL NOT NULL DEFAULT 0.10,
        tax_amount REAL NOT NULL DEFAULT 0.0,
        line_total REAL NOT NULL,
        FOREIGN KEY (sale_id) REFERENCES local_sales(id) ON DELETE CASCADE
      );
    ''');

    // 6. Local Invoices
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_invoices (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        invoice_number TEXT NOT NULL,
        invoice_type TEXT NOT NULL DEFAULT 'SALES',
        category_label TEXT NOT NULL,
        customer_id TEXT,
        customer_name TEXT NOT NULL,
        issue_date TEXT NOT NULL,
        due_date TEXT NOT NULL,
        subtotal REAL NOT NULL,
        tax_amount REAL NOT NULL,
        total_amount REAL NOT NULL,
        paid_amount REAL NOT NULL DEFAULT 0.0,
        credited_amount REAL NOT NULL DEFAULT 0.0,
        status TEXT NOT NULL,
        notes TEXT,
        order_number TEXT,
        subject TEXT,
        payment_terms TEXT DEFAULT 'Due on Receipt',
        template_family TEXT DEFAULT 'APEX_MODERN',
        is_tax_inclusive INTEGER NOT NULL DEFAULT 0,
        customer_notes TEXT,
        terms_and_conditions TEXT,
        lines_json TEXT,
        is_read_only INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');

    // 7. Local Expenses
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_expenses (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        expense_code TEXT,
        category_id TEXT NOT NULL,
        category_name TEXT NOT NULL,
        supplier_id TEXT,
        supplier_name TEXT,
        party_id TEXT,
        payee_name TEXT,
        description TEXT NOT NULL,
        amount REAL NOT NULL,
        tax_amount REAL NOT NULL DEFAULT 0.0,
        total REAL NOT NULL,
        paid_amount REAL NOT NULL DEFAULT 0.0,
        balance_due REAL NOT NULL DEFAULT 0.0,
        status TEXT NOT NULL DEFAULT 'PAID',
        payment_source TEXT NOT NULL DEFAULT 'BANK',
        funding_source TEXT,
        funded_by_user_id TEXT,
        funded_by_party_id TEXT,
        funded_by_label TEXT,
        reimbursement_status TEXT,
        reimbursed_amount REAL NOT NULL DEFAULT 0.0,
        expense_date TEXT NOT NULL,
        due_date TEXT,
        created_at TEXT NOT NULL
      );
    ''');

    // 8. Local Accounts (Chart of Accounts snapshot)
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_accounts (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        normal_balance TEXT NOT NULL DEFAULT 'DEBIT',
        is_system INTEGER NOT NULL DEFAULT 0,
        balance REAL NOT NULL DEFAULT 0.0
      );
    ''');

    // 8b. Local Purchases (Bills snapshot)
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_purchases (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        bill_number TEXT NOT NULL,
        supplier_id TEXT,
        party_id TEXT,
        supplier_name TEXT NOT NULL,
        funding_source TEXT,
        funded_by_user_id TEXT,
        funded_by_party_id TEXT,
        funded_by_label TEXT,
        reimbursement_status TEXT,
        reimbursed_amount REAL NOT NULL DEFAULT 0.0,
        bill_date TEXT NOT NULL,
        due_date TEXT NOT NULL,
        subtotal REAL NOT NULL,
        tax_amount REAL NOT NULL,
        total_amount REAL NOT NULL,
        paid_amount REAL NOT NULL DEFAULT 0.0,
        credited_amount REAL NOT NULL DEFAULT 0.0,
        status TEXT NOT NULL,
        notes TEXT,
        created_at TEXT NOT NULL
      );
    ''');

    // 8d. Local Credit Notes (Phase 2)
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_credit_notes (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        credit_note_number TEXT NOT NULL,
        invoice_id TEXT,
        invoice_number TEXT,
        customer_id TEXT,
        customer_name TEXT NOT NULL,
        issue_date TEXT NOT NULL,
        reason TEXT,
        notes TEXT,
        template_family TEXT NOT NULL DEFAULT 'APEX_MODERN',
        subtotal REAL NOT NULL,
        tax_amount REAL NOT NULL,
        total_amount REAL NOT NULL,
        applied_amount REAL NOT NULL DEFAULT 0.0,
        restock_items INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'ISSUED',
        items_json TEXT NOT NULL DEFAULT '[]',
        created_at TEXT NOT NULL
      );
    ''');

    // 8e. Local Vendor Credits (Phase 2)
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_vendor_credits (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        credit_number TEXT NOT NULL,
        bill_id TEXT,
        bill_number TEXT,
        supplier_id TEXT,
        supplier_name TEXT NOT NULL,
        issue_date TEXT NOT NULL,
        reason TEXT,
        notes TEXT,
        subtotal REAL NOT NULL,
        tax_amount REAL NOT NULL,
        total_amount REAL NOT NULL,
        applied_amount REAL NOT NULL DEFAULT 0.0,
        reduce_stock INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'OPEN',
        items_json TEXT NOT NULL DEFAULT '[]',
        created_at TEXT NOT NULL
      );
    ''');

    // 8f. Local Estimates & Purchase Orders (Phase 3)
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_estimates (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        estimate_number TEXT NOT NULL,
        customer_id TEXT,
        customer_name TEXT NOT NULL,
        status TEXT NOT NULL,
        json_data TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_purchase_orders (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        po_number TEXT NOT NULL,
        supplier_id TEXT NOT NULL,
        supplier_name TEXT NOT NULL,
        status TEXT NOT NULL,
        json_data TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');

    // 8g. Local Vouchers & Delivery Notes (Phase 4)
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_receipt_vouchers (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        voucher_number TEXT NOT NULL,
        json_data TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_payment_vouchers (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        voucher_number TEXT NOT NULL,
        json_data TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_delivery_notes (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        dn_number TEXT NOT NULL,
        json_data TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');

    // 8h. Local Bank Reconciliations snapshot (Phase 5)
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_bank_reconciliations (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        reconciliation_number TEXT NOT NULL,
        status TEXT NOT NULL,
        json_data TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');

    // 8c. Local Journal Entries snapshot
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_journal_entries (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        entry_number TEXT NOT NULL,
        date TEXT NOT NULL,
        description TEXT NOT NULL,
        reference_type TEXT,
        reference_id TEXT,
        status TEXT NOT NULL DEFAULT 'POSTED',
        lines_json TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');

    // 9. Transactional Sync Outbox
    batch.execute('''
      CREATE TABLE IF NOT EXISTS sync_outbox (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        action TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'PENDING',
        attempts INTEGER NOT NULL DEFAULT 0,
        last_error TEXT
      );
    ''');

    // 10. Sync Metadata (key-value storage for last_sync_time, device_id, etc.)
    batch.execute('''
      CREATE TABLE IF NOT EXISTS sync_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    // 11. Team, RBAC, Audit Logs & Expense Configuration (Complete Local DB)
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_members (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        name TEXT NOT NULL,
        json_data TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_roles (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        name TEXT NOT NULL,
        json_data TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_activity_logs (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        json_data TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_expense_categories (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        name TEXT NOT NULL,
        json_data TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_recurring_expenses (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        title TEXT NOT NULL,
        json_data TEXT NOT NULL
      );
    ''');

    // 12. Month-1 Categorization Rules & Reversible Import Batches
    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_categorization_rules (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        keyword TEXT NOT NULL,
        account_code TEXT NOT NULL,
        account_name TEXT NOT NULL,
        category_name TEXT NOT NULL,
        vat_rate REAL NOT NULL DEFAULT 0.10,
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_import_batches (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        batch_type TEXT NOT NULL,
        cut_off_date TEXT NOT NULL,
        summary TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'COMMITTED',
        created_ids_json TEXT NOT NULL DEFAULT '[]',
        created_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_receipt_cache (
        movement_id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        file_name TEXT,
        file_data TEXT NOT NULL,
        cached_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_parties (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        name TEXT NOT NULL,
        party_type TEXT NOT NULL,
        json_data TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    batch.execute('''
      CREATE TABLE IF NOT EXISTS local_account_groups (
        id TEXT PRIMARY KEY,
        company_id TEXT NOT NULL,
        json_data TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    await batch.commit(noResult: true);
  }
}
