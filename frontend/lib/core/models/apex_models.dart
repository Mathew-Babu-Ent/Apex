// Clean domain models matching Apex Fastify + Prisma PostgreSQL API payloads.
// Completely replaces static demo fixtures with typed JSON parsers and serializers.

double _toDouble(dynamic value, [double fallback = 0.0]) {
  if (value == null) return fallback;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString()) ?? fallback;
}

int _toInt(dynamic value, [int fallback = 0]) {
  if (value == null) return fallback;
  if (value is num) return value.round();
  return int.tryParse(value.toString()) ?? fallback;
}

DateTime _toDate(dynamic value, [DateTime? fallback]) {
  if (value == null) return fallback ?? DateTime.now();
  if (value is DateTime) return value;
  return DateTime.tryParse(value.toString()) ?? (fallback ?? DateTime.now());
}

class AuthUserModel {
  final String id;
  final String email;
  final String fullName;
  final bool isMfaEnabled;

  AuthUserModel({
    required this.id,
    required this.email,
    required this.fullName,
    this.isMfaEnabled = false,
  });

  factory AuthUserModel.fromJson(Map<String, dynamic> json) => AuthUserModel(
        id: json['id']?.toString() ?? '',
        email: json['email']?.toString() ?? '',
        fullName: json['fullName']?.toString() ?? json['name']?.toString() ?? 'User',
        isMfaEnabled: json['isMfaEnabled'] == true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'fullName': fullName,
        'isMfaEnabled': isMfaEnabled,
      };
}

class CompanyOptionModel {
  final String companyId;
  final String name;
  final String? crNumber;

  CompanyOptionModel({
    required this.companyId,
    required this.name,
    this.crNumber,
  });

  factory CompanyOptionModel.fromJson(Map<String, dynamic> json) => CompanyOptionModel(
        companyId: json['companyId']?.toString() ?? json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        crNumber: json['crNumber']?.toString(),
      );
}

class CompanyModel {
  final String id;
  final String name;
  final String legalName;
  final String crNumber;
  final String vatNumber;
  final String currency;
  final String email;
  final String phone;
  final String address;
  final String skuPrefix;
  final Map<String, dynamic> invoiceSettings;

  CompanyModel({
    required this.id,
    required this.name,
    required this.legalName,
    required this.crNumber,
    required this.vatNumber,
    required this.currency,
    required this.email,
    required this.phone,
    required this.address,
    this.skuPrefix = 'PR',
    this.invoiceSettings = const {},
  });

  String get skuFormatHint => '$skuPrefix-XXX (e.g. $skuPrefix-001)';

  bool isValidSku(String sku) {
    final normalized = sku.trim().toUpperCase();
    return RegExp('^${RegExp.escape(skuPrefix)}-\\d{3,}\$').hasMatch(normalized);
  }

  factory CompanyModel.fromJson(Map<String, dynamic> json) => CompanyModel(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? 'Apex Business',
        legalName: json['legalName']?.toString() ?? json['name']?.toString() ?? '',
        crNumber: json['crNumber']?.toString() ?? '',
        vatNumber: json['vatNumber']?.toString() ?? '',
        currency: json['currency']?.toString() ?? 'BHD',
        email: json['email']?.toString() ?? '',
        phone: json['phone']?.toString() ?? '',
        address: json['address']?.toString() ?? '',
        skuPrefix: (json['skuPrefix']?.toString().trim().isNotEmpty == true)
            ? json['skuPrefix']!.toString().trim().toUpperCase()
            : 'PR',
        invoiceSettings: json['invoiceSettings'] is Map<String, dynamic>
            ? Map<String, dynamic>.from(json['invoiceSettings'] as Map)
            : const {},
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'legalName': legalName,
        'crNumber': crNumber,
        'vatNumber': vatNumber,
        'currency': currency,
        'email': email,
        'phone': phone,
        'address': address,
        'skuPrefix': skuPrefix,
        'invoiceSettings': invoiceSettings,
      };
}

class RoleModel {
  final String id;
  final String name;
  final String description;
  final int priority;
  final int colorHex;
  final bool isSystem;
  final int memberCount;
  List<String> permissions;

  RoleModel({
    required this.id,
    required this.name,
    required this.description,
    required this.priority,
    required this.colorHex,
    this.isSystem = false,
    this.memberCount = 0,
    required this.permissions,
  });

  factory RoleModel.fromJson(Map<String, dynamic> json) {
    final permsRaw = json['permissions'];
    final List<String> permKeys = [];
    if (permsRaw is List) {
      for (final p in permsRaw) {
        if (p is String) {
          permKeys.add(p);
        } else if (p is Map && p['permission'] is Map) {
          permKeys.add(p['permission']['key']?.toString() ?? '');
        } else if (p is Map && p['key'] != null) {
          permKeys.add(p['key'].toString());
        }
      }
    }
    return RoleModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      priority: _toInt(json['priority'], 50),
      colorHex: _toInt(json['colorHex'], 0xFF4B5563),
      isSystem: json['isSystem'] == true,
      memberCount: _toInt(json['memberCount'], 0),
      permissions: permKeys.where((k) => k.isNotEmpty).toList(),
    );
  }
}

class PermissionItem {
  final String id;
  final String key;
  final String label;
  final String description;

  PermissionItem({
    this.id = '',
    required this.key,
    required this.label,
    required this.description,
  });

  factory PermissionItem.fromJson(Map<String, dynamic> json) => PermissionItem(
        id: json['id']?.toString() ?? '',
        key: json['key']?.toString() ?? '',
        label: json['name']?.toString() ?? json['label']?.toString() ?? json['key']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
      );
}

class PermissionCategory {
  final String key;
  final String title;
  final List<PermissionItem> items;

  PermissionCategory({
    required this.key,
    required this.title,
    required this.items,
  });
}

class MemberModel {
  final String id;
  final String userId;
  final String name;
  final String email;
  final String initials;
  final String status;
  List<String> roleIds;
  final DateTime joinedDate;
  final String lastActive;

  MemberModel({
    required this.id,
    this.userId = '',
    required this.name,
    required this.email,
    required this.initials,
    required this.status,
    required this.roleIds,
    required this.joinedDate,
    required this.lastActive,
  });

  factory MemberModel.fromJson(Map<String, dynamic> json) {
    final user = (json['user'] is Map) ? json['user'] as Map<String, dynamic> : json;
    final fullName = (json['fullName'] ?? json['name'] ?? user['fullName'] ?? 'Team Member').toString();
    final parts = fullName.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    final initials = parts.length >= 2
        ? '${parts[0][0]}${parts[1][0]}'.toUpperCase()
        : (parts.isNotEmpty ? parts[0].substring(0, parts[0].length >= 2 ? 2 : 1).toUpperCase() : 'US');

    final List<String> roleIds = [];
    final rolesRaw = json['roles'] ?? json['roleIds'];
    if (rolesRaw is List) {
      for (final r in rolesRaw) {
        if (r is String) {
          roleIds.add(r);
        } else if (r is Map && r['roleId'] != null) {
          roleIds.add(r['roleId'].toString());
        } else if (r is Map && r['role'] is Map && r['role']['id'] != null) {
          roleIds.add(r['role']['id'].toString());
        } else if (r is Map && r['id'] != null) {
          roleIds.add(r['id'].toString());
        }
      }
    }

    return MemberModel(
      id: json['id']?.toString() ?? '',
      userId: (json['userId'] ?? user['id'] ?? json['id'] ?? '').toString(),
      name: fullName,
      email: (json['email'] ?? user['email'] ?? '').toString(),
      initials: initials,
      status: (json['status']?.toString() ?? 'ACTIVE'),
      roleIds: roleIds,
      joinedDate: _toDate(json['joinedAt'] ?? json['createdAt']),
      lastActive: json['lastActive']?.toString() ?? 'Active',
    );
  }
}

class ProductModel {
  final String id;
  String name;
  final String sku;
  final String barcode;
  String category;
  final String? categoryId;
  double purchaseCost;
  double sellingPrice;
  int stockQuantity;
  int reorderThreshold;
  String unit;
  double taxRate;
  DateTime? remindAt;
  final DateTime createdAt;

  ProductModel({
    required this.id,
    required this.name,
    required this.sku,
    required this.barcode,
    required this.category,
    this.categoryId,
    required this.purchaseCost,
    required this.sellingPrice,
    required this.stockQuantity,
    required this.reorderThreshold,
    this.unit = 'pcs',
    this.taxRate = 10.0,
    this.remindAt,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  bool get isLowStock => stockQuantity <= reorderThreshold;
  bool get isReminderDue {
    if (remindAt == null) return false;
    final now = DateTime.now();
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
    return !remindAt!.isAfter(todayEnd);
  }

  double get totalValuation => purchaseCost * stockQuantity;

  factory ProductModel.fromJson(Map<String, dynamic> json) => ProductModel(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        sku: json['sku']?.toString() ?? '',
        barcode: json['barcode']?.toString() ?? '',
        category: json['category']?.toString() ?? 'Uncategorized',
        categoryId: json['categoryId']?.toString(),
        purchaseCost: _toDouble(json['purchaseCost']),
        sellingPrice: _toDouble(json['sellingPrice']),
        stockQuantity: _toInt(json['stockQuantity']),
        reorderThreshold: _toInt(json['reorderThreshold'], 5),
        unit: json['unit']?.toString() ?? 'pcs',
        taxRate: _toDouble(json['taxRate'], 10.0),
        remindAt: json['remindAt'] != null ? DateTime.tryParse(json['remindAt'].toString()) : null,
        createdAt: _toDate(json['createdAt']),
      );
}

class ProductCategoryModel {
  final String id;
  final String name;
  final String? parentId;

  ProductCategoryModel({required this.id, required this.name, this.parentId});

  factory ProductCategoryModel.fromJson(Map<String, dynamic> json) => ProductCategoryModel(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        parentId: json['parentId']?.toString(),
      );
}

class SupplierModel {
  final String id;
  final String name;
  final String? contactPerson;
  final String? email;
  final String? phone;

  SupplierModel({
    required this.id,
    required this.name,
    this.contactPerson,
    this.email,
    this.phone,
  });

  factory SupplierModel.fromJson(Map<String, dynamic> json) => SupplierModel(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        contactPerson: json['contactPerson']?.toString(),
        email: json['email']?.toString(),
        phone: json['phone']?.toString(),
      );
}

class CartItemModel {
  final ProductModel product;
  int quantity;
  double discount;

  CartItemModel({
    required this.product,
    this.quantity = 1,
    this.discount = 0.0,
  });

  double get lineSubtotal => (product.sellingPrice * quantity) - discount;
  double get vatAmount => lineSubtotal * (product.taxRate / 100.0);
  double get lineTotal => lineSubtotal + vatAmount;
}

class AccountModel {
  final String id;
  final String code;
  String name;
  String category;
  final String? parentCode;
  String normalBalance;
  double currentBalance;
  final bool isActive;
  final bool isSystem;
  final DateTime createdAt;

  AccountModel({
    String? id,
    required this.code,
    required this.name,
    required this.category,
    this.parentCode,
    required this.normalBalance,
    required this.currentBalance,
    this.isActive = true,
    this.isSystem = false,
    DateTime? createdAt,
  })  : id = id ?? 'ACC-$code',
        createdAt = createdAt ?? DateTime.now();

  factory AccountModel.fromJson(Map<String, dynamic> json) {
    final rawType = (json['type'] ?? json['category'] ?? 'ASSET').toString();
    final categoryLabel = rawType[0].toUpperCase() + rawType.substring(1).toLowerCase();
    final nbRaw = (json['normalBalance'] ?? 'DEBIT').toString().toUpperCase();
    return AccountModel(
      id: json['id']?.toString() ?? 'ACC-${json['code']}',
      code: json['code']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      category: categoryLabel,
      parentCode: json['parentCode']?.toString(),
      normalBalance: nbRaw == 'CREDIT' ? 'Credit' : 'Debit',
      currentBalance: _toDouble(json['balance'] ?? json['currentBalance']),
      isActive: json['isActive'] != false,
      isSystem: json['isSystem'] == true,
      createdAt: _toDate(json['createdAt']),
    );
  }
}

class JournalLineModel {
  final String accountId;
  final String accountCode;
  final String accountName;
  final double debit;
  final double credit;
  final String description;

  JournalLineModel({
    this.accountId = '',
    required this.accountCode,
    required this.accountName,
    required this.debit,
    required this.credit,
    this.description = '',
  });

  factory JournalLineModel.fromJson(Map<String, dynamic> json) {
    final acc = json['account'] is Map ? json['account'] as Map<String, dynamic> : const <String, dynamic>{};
    return JournalLineModel(
      accountId: json['accountId']?.toString() ?? acc['id']?.toString() ?? '',
      accountCode: (json['accountCode'] ?? acc['code'] ?? '').toString(),
      accountName: (json['accountName'] ?? acc['name'] ?? '').toString(),
      debit: _toDouble(json['debit']),
      credit: _toDouble(json['credit']),
      description: json['description']?.toString() ?? '',
    );
  }
}

class JournalEditRecord {
  final String editedBy;
  final DateTime timestamp;
  final String note;

  JournalEditRecord({
    required this.editedBy,
    required this.timestamp,
    required this.note,
  });
}

class JournalEntryModel {
  final String id;
  final String referenceNumber;
  DateTime date;
  String description;
  final String sourceTransaction;
  String status;
  final String createdBy;
  List<JournalLineModel> lines;
  List<JournalEditRecord> editHistory;

  JournalEntryModel({
    required this.id,
    required this.referenceNumber,
    required this.date,
    required this.description,
    required this.sourceTransaction,
    required this.status,
    required this.createdBy,
    required this.lines,
    List<JournalEditRecord>? editHistory,
  }) : editHistory = editHistory ?? [];

  double get totalDebit => lines.fold(0, (sum, line) => sum + line.debit);
  double get totalCredit => lines.fold(0, (sum, line) => sum + line.credit);
  bool get isBalanced => (totalDebit - totalCredit).abs() < 0.0001;

  factory JournalEntryModel.fromJson(Map<String, dynamic> json) {
    final linesList = (json['lines'] is List)
        ? (json['lines'] as List)
            .whereType<Map<String, dynamic>>()
            .map(JournalLineModel.fromJson)
            .toList()
        : <JournalLineModel>[];
    final auditsList = (json['editAudits'] is List)
        ? (json['editAudits'] as List)
            .whereType<Map<String, dynamic>>()
            .map((a) {
              final ed = a['editedBy'] is Map ? a['editedBy'] as Map<String, dynamic> : null;
              return JournalEditRecord(
                editedBy: ed?['fullName']?.toString() ?? ed?['email']?.toString() ?? 'Accountant',
                timestamp: _toDate(a['timestamp']),
                note: a['reasonNote']?.toString() ?? '',
              );
            })
            .toList()
        : <JournalEditRecord>[];
    final userObj = json['createdBy'] is Map ? json['createdBy'] as Map<String, dynamic> : null;
    final rawStatus = (json['status'] ?? 'POSTED').toString();
    final normalizedStatus = rawStatus[0].toUpperCase() + rawStatus.substring(1).toLowerCase();
    return JournalEntryModel(
      id: json['id']?.toString() ?? '',
      referenceNumber: json['entryNumber']?.toString() ?? json['referenceNumber']?.toString() ?? '',
      date: _toDate(json['date'] ?? json['transactionDate'] ?? json['postingDate']),
      description: json['description']?.toString() ?? '',
      sourceTransaction: json['referenceType']?.toString() ?? json['sourceTransaction']?.toString() ?? 'MANUAL',
      status: normalizedStatus,
      createdBy: userObj?['fullName']?.toString() ?? json['createdBy']?.toString() ?? 'System',
      lines: linesList,
      editHistory: auditsList,
    );
  }
}

class ActivityLogModel {
  final String id;
  final DateTime timestamp;
  final String memberName;
  final String action;
  final String category;
  final String relatedRecord;
  final String result;

  ActivityLogModel({
    required this.id,
    required this.timestamp,
    required this.memberName,
    required this.action,
    required this.category,
    required this.relatedRecord,
    required this.result,
  });

  factory ActivityLogModel.fromJson(Map<String, dynamic> json) {
    final user = json['user'] is Map ? json['user'] as Map<String, dynamic> : null;
    return ActivityLogModel(
      id: json['id']?.toString() ?? '',
      timestamp: _toDate(json['createdAt'] ?? json['timestamp']),
      memberName: user?['fullName']?.toString() ?? json['memberName']?.toString() ?? 'System',
      action: json['action']?.toString() ?? '',
      category: json['entityType']?.toString() ?? json['category']?.toString() ?? 'System',
      relatedRecord: json['entityId']?.toString() ?? json['relatedRecord']?.toString() ?? '-',
      result: 'Success',
    );
  }
}

class InvoiceLineModel {
  String description;
  double quantity;
  double unitPrice;
  String vatTreatment;

  InvoiceLineModel({
    required this.description,
    required this.quantity,
    required this.unitPrice,
    this.vatTreatment = 'standard',
  });

  double get netAmount => quantity * unitPrice;
  double get vatRate => vatTreatment == 'standard' ? 0.10 : 0.0;
  double get vatAmount => netAmount * vatRate;
  double get totalAmount => netAmount + vatAmount;

  factory InvoiceLineModel.fromJson(Map<String, dynamic> json) {
    final rate = _toDouble(json['taxRate'], 10.0);
    return InvoiceLineModel(
      description: json['description']?.toString() ?? '',
      quantity: _toDouble(json['quantity'], 1),
      unitPrice: _toDouble(json['unitPrice']),
      vatTreatment: rate > 0 ? 'standard' : 'zero',
    );
  }
}

class InvoiceModel {
  final String id;
  final String invoiceNumber;
  final String invoiceType; // SALES | PURCHASES | EXPENSES
  final String categoryLabel; // e.g. Sales / POS, Purchases / Bill, Expenses/Rent
  final String? customerId;
  String customerName;
  DateTime issueDate;
  DateTime dueDate;
  double subtotal;
  double taxAmount;
  double totalAmount;
  double paidAmount;
  String status;
  List<InvoiceLineModel> lines;
  String notes;
  final bool isReadOnlyEntry;
  final DateTime createdAt;

  InvoiceModel({
    required this.id,
    required this.invoiceNumber,
    this.invoiceType = 'SALES',
    this.categoryLabel = 'Sales / Tax Invoice',
    this.customerId,
    required this.customerName,
    required this.issueDate,
    required this.dueDate,
    required this.subtotal,
    required this.taxAmount,
    required this.totalAmount,
    required this.paidAmount,
    required this.status,
    this.lines = const [],
    this.notes = '',
    this.isReadOnlyEntry = false,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? issueDate;

  double get balanceDue => (totalAmount - paidAmount).clamp(0.0, double.infinity);

  factory InvoiceModel.fromJson(Map<String, dynamic> json) {
    final cust = json['customer'] is Map ? json['customer'] as Map<String, dynamic> : null;
    final linesRaw = json['lines'] is List
        ? (json['lines'] as List).whereType<Map<String, dynamic>>().map(InvoiceLineModel.fromJson).toList()
        : <InvoiceLineModel>[];
    final rawStatus = (json['status'] ?? 'ISSUED').toString().toUpperCase();
    final displayStatus = switch (rawStatus) {
      'PAID' => 'Paid',
      'PARTIALLY_PAID' || 'PARTIAL' => 'Partial',
      'OVERDUE' => 'Overdue',
      'CANCELLED' => 'Cancelled',
      'DRAFT' => 'Draft',
      _ => 'Issued',
    };
    final rawType = (json['invoiceType'] ?? 'SALES').toString().toUpperCase();
    final catLabel = json['categoryLabel']?.toString() ??
        (rawType == 'PURCHASES'
            ? 'Purchases'
            : rawType == 'EXPENSES'
                ? 'Expenses'
                : 'Sales / Tax Invoice');
    return InvoiceModel(
      id: json['id']?.toString() ?? '',
      invoiceNumber: json['invoiceNumber']?.toString() ?? '',
      invoiceType: rawType,
      categoryLabel: catLabel,
      customerId: json['customerId']?.toString() ?? cust?['id']?.toString(),
      customerName: json['partyName']?.toString() ??
          cust?['name']?.toString() ??
          json['customerName']?.toString() ??
          'Walk-in Customer',
      issueDate: _toDate(json['issueDate']),
      dueDate: _toDate(json['dueDate']),
      subtotal: _toDouble(json['subtotal']),
      taxAmount: _toDouble(json['taxAmount'] ?? json['taxTotal']),
      totalAmount: _toDouble(json['total']),
      paidAmount: _toDouble(json['amountPaid']),
      status: displayStatus,
      lines: linesRaw,
      notes: json['notes']?.toString() ?? '',
      isReadOnlyEntry: json['isReadOnlyEntry'] == true,
      createdAt: _toDate(json['createdAt']),
    );
  }
}

class StockMovementModel {
  final String id;
  final String productId;
  final String productSku;
  DateTime date;
  String type;
  String productName;
  int quantity;
  double costPerUnit;
  double totalCost;
  String paymentMethod;
  double cashAmount;
  double bankAmount;
  double creditAmount;
  final String reference;
  final String recordedBy;
  final String? supplierId;
  String supplierName;
  String supplierContactPerson;
  String supplierCompanyName;
  String supplierPhone;
  String supplierEmail;
  final String? journalEntryId;
  final String? journalEntryNumber;
  final bool hasReceipt;
  final String? receiptPhotoName;
  final String? note;
  final DateTime createdAt;

  StockMovementModel({
    required this.id,
    this.productId = '',
    this.productSku = '',
    required this.date,
    required this.type,
    required this.productName,
    required this.quantity,
    this.costPerUnit = 0.0,
    this.totalCost = 0.0,
    this.paymentMethod = 'CASH',
    this.cashAmount = 0.0,
    this.bankAmount = 0.0,
    this.creditAmount = 0.0,
    required this.reference,
    required this.recordedBy,
    this.supplierId,
    this.supplierName = '—',
    this.supplierContactPerson = '—',
    this.supplierCompanyName = '—',
    this.supplierPhone = '—',
    this.supplierEmail = '—',
    this.journalEntryId,
    this.journalEntryNumber,
    this.hasReceipt = false,
    this.receiptPhotoName,
    this.note,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? date;

  factory StockMovementModel.fromJson(Map<String, dynamic> json) {
    final prod = json['product'] is Map ? json['product'] as Map<String, dynamic> : null;
    final sup = json['supplier'] is Map ? json['supplier'] as Map<String, dynamic> : null;
    final user = json['createdBy'] is Map ? json['createdBy'] as Map<String, dynamic> : null;
    final je = json['journalEntry'] is Map ? json['journalEntry'] as Map<String, dynamic> : null;
    final recName = (json['receiptFileName'] ?? json['receiptPhotoName'])?.toString();
    return StockMovementModel(
      id: json['id']?.toString() ?? '',
      productId: json['productId']?.toString() ?? prod?['id']?.toString() ?? '',
      productSku: prod?['sku']?.toString() ?? '',
      date: _toDate(json['timestamp'] ?? json['createdAt']),
      type: json['movementType']?.toString() ?? 'ADJUSTMENT',
      productName: prod?['name']?.toString() ?? json['productName']?.toString() ?? 'Item',
      quantity: _toInt(json['quantity']),
      costPerUnit: _toDouble(json['costPerUnit']),
      totalCost: _toDouble(json['totalCost']),
      paymentMethod: json['paymentMethod']?.toString() ?? 'CASH',
      cashAmount: _toDouble(json['cashAmount']),
      bankAmount: _toDouble(json['bankAmount']),
      creditAmount: _toDouble(json['creditAmount']),
      reference: json['referenceId']?.toString() ?? '—',
      recordedBy: user?['fullName']?.toString() ?? 'Staff',
      supplierId: json['supplierId']?.toString() ?? sup?['id']?.toString(),
      supplierName: sup?['name']?.toString() ?? '—',
      supplierCompanyName: sup?['name']?.toString() ?? '—',
      supplierContactPerson: sup?['contactPerson']?.toString() ?? '—',
      supplierPhone: sup?['phone']?.toString() ?? '—',
      supplierEmail: sup?['email']?.toString() ?? '—',
      journalEntryId: json['journalEntryId']?.toString() ?? je?['id']?.toString(),
      journalEntryNumber: json['journalEntryNumber']?.toString() ?? je?['entryNumber']?.toString(),
      hasReceipt: json['hasReceipt'] == true || (recName != null && recName.isNotEmpty),
      receiptPhotoName: recName,
      note: json['note']?.toString(),
      createdAt: _toDate(json['timestamp'] ?? json['createdAt']),
    );
  }
}

class PurchaseBillItemModel {
  String description;
  double quantity;
  double unitCost;
  double taxRate;

  PurchaseBillItemModel({
    required this.description,
    required this.quantity,
    required this.unitCost,
    this.taxRate = 0.10,
  });

  double get netAmount => quantity * unitCost;
  double get taxAmount => netAmount * taxRate;
  double get totalAmount => netAmount + taxAmount;

  factory PurchaseBillItemModel.fromJson(Map<String, dynamic> json) => PurchaseBillItemModel(
        description: json['description']?.toString() ?? '',
        quantity: _toDouble(json['quantity'], 1),
        unitCost: _toDouble(json['unitPrice'] ?? json['unitCost']),
        taxRate: (_toDouble(json['taxRate'], 10.0)) / 100.0,
      );
}

class PurchaseBillModel {
  final String id;
  final String billNumber;
  String vendorName;
  String vendorCompany;
  String vendorPhone;
  String vendorEmail;
  DateTime billDate;
  DateTime dueDate;
  double subtotal;
  double taxAmount;
  double totalAmount;
  double paidAmount;
  String status;
  String paymentSource;
  String category;
  List<PurchaseBillItemModel> items;
  String notes;
  final DateTime createdAt;

  PurchaseBillModel({
    required this.id,
    required this.billNumber,
    required this.vendorName,
    required this.vendorCompany,
    required this.vendorPhone,
    required this.vendorEmail,
    required this.billDate,
    required this.dueDate,
    required this.subtotal,
    required this.taxAmount,
    required this.totalAmount,
    required this.paidAmount,
    required this.status,
    required this.paymentSource,
    required this.category,
    required this.items,
    this.notes = '',
    DateTime? createdAt,
  }) : createdAt = createdAt ?? billDate;

  double get balanceDue => (totalAmount - paidAmount).clamp(0.0, double.infinity);

  factory PurchaseBillModel.fromJson(Map<String, dynamic> json) {
    final sup = json['supplier'] is Map ? json['supplier'] as Map<String, dynamic> : null;
    final itemsRaw = json['items'] is List
        ? (json['items'] as List).whereType<Map<String, dynamic>>().map(PurchaseBillItemModel.fromJson).toList()
        : <PurchaseBillItemModel>[];
    final rawStatus = (json['status'] ?? 'UNPAID').toString().toUpperCase();
    final displayStatus = switch (rawStatus) {
      'PAID' => 'Paid',
      'PARTIAL' => 'Partial',
      'OVERDUE' => 'Overdue',
      _ => 'Pending',
    };
    return PurchaseBillModel(
      id: json['id']?.toString() ?? '',
      billNumber: json['billNumber']?.toString() ?? '',
      vendorName: sup?['contactPerson']?.toString() ?? sup?['name']?.toString() ?? json['vendorName']?.toString() ?? 'Supplier',
      vendorCompany: sup?['name']?.toString() ?? 'Supplier',
      vendorPhone: sup?['phone']?.toString() ?? '—',
      vendorEmail: sup?['email']?.toString() ?? '—',
      billDate: _toDate(json['billDate']),
      dueDate: _toDate(json['dueDate']),
      subtotal: _toDouble(json['subtotal']),
      taxAmount: _toDouble(json['taxAmount']),
      totalAmount: _toDouble(json['total']),
      paidAmount: _toDouble(json['amountPaid']),
      status: displayStatus,
      paymentSource: json['paymentSource']?.toString() ?? 'Bank',
      category: 'Inventory & Operating',
      items: itemsRaw,
      notes: json['notes']?.toString() ?? '',
      createdAt: _toDate(json['createdAt']),
    );
  }
}

class ExpenseCategoryModel {
  final String id;
  final String name;
  final String? defaultAccountId;

  ExpenseCategoryModel({required this.id, required this.name, this.defaultAccountId});

  factory ExpenseCategoryModel.fromJson(Map<String, dynamic> json) => ExpenseCategoryModel(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        defaultAccountId: json['defaultAccountId']?.toString(),
      );
}

class ExpenseModel {
  final String id;
  final String expenseCode;
  String category;
  final String? categoryId;
  String description;
  double amount;
  double taxAmount;
  String paymentSource;
  DateTime date;
  final String loggedBy;
  final String? receiptRef;
  final bool hasReceipt;
  final String? journalEntryNumber;
  final DateTime createdAt;

  ExpenseModel({
    required this.id,
    required this.expenseCode,
    required this.category,
    this.categoryId,
    required this.description,
    required this.amount,
    this.taxAmount = 0.0,
    required this.paymentSource,
    required this.date,
    required this.loggedBy,
    this.receiptRef,
    this.hasReceipt = false,
    this.journalEntryNumber,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? date;

  factory ExpenseModel.fromJson(Map<String, dynamic> json) {
    final cat = json['category'] is Map ? json['category'] as Map<String, dynamic> : null;
    final sup = json['supplier'] is Map ? json['supplier'] as Map<String, dynamic> : null;
    final je = json['journalEntry'] is Map ? json['journalEntry'] as Map<String, dynamic> : null;
    final methodRaw = (json['paymentMethod'] ?? 'BANK_TRANSFER').toString().toUpperCase();
    final payLabel = methodRaw == 'CASH'
        ? 'Cash'
        : methodRaw == 'PETTY_CASH'
            ? 'Petty Cash'
            : 'Bank';
    final recName = json['receiptFileName']?.toString() ?? json['receiptUrl']?.toString();
    return ExpenseModel(
      id: json['id']?.toString() ?? '',
      expenseCode: json['expenseNumber']?.toString() ??
          json['expenseCode']?.toString() ??
          'EXP-${(json['id']?.toString() ?? '').padRight(6).substring(0, 6).trim().toUpperCase()}',
      category: cat?['name']?.toString() ?? json['categoryName']?.toString() ?? 'Other',
      categoryId: json['categoryId']?.toString() ?? cat?['id']?.toString(),
      description: json['description']?.toString() ?? '',
      amount: _toDouble(json['total'] ?? json['amount']),
      taxAmount: _toDouble(json['taxAmount']),
      paymentSource: payLabel,
      date: _toDate(json['expenseDate'] ?? json['date'] ?? json['createdAt']),
      loggedBy: sup?['name']?.toString() ?? json['vendorName']?.toString() ?? 'Staff',
      receiptRef: recName,
      hasReceipt: json['hasReceipt'] == true || (recName != null && recName.isNotEmpty),
      journalEntryNumber: je?['entryNumber']?.toString(),
      createdAt: _toDate(json['createdAt']),
    );
  }
}

class RecurringExpenseModel {
  final String id;
  final String title;
  final String category;
  final String description;
  final double amount;
  final String paymentSource;
  final String frequency;
  DateTime lastExpenseDate;
  DateTime nextExpenseDate;
  String status;

  RecurringExpenseModel({
    required this.id,
    required this.title,
    required this.category,
    required this.description,
    required this.amount,
    required this.paymentSource,
    required this.frequency,
    required this.lastExpenseDate,
    required this.nextExpenseDate,
    this.status = 'Active',
  });

  factory RecurringExpenseModel.fromJson(Map<String, dynamic> json) {
    final cat = json['category'] is Map ? json['category'] as Map<String, dynamic> : null;
    return RecurringExpenseModel(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? json['description']?.toString() ?? 'Recurring Expense',
      category: cat?['name']?.toString() ?? 'Operating',
      description: json['description']?.toString() ?? '',
      amount: _toDouble(json['amount']),
      paymentSource: json['paymentAccountCode']?.toString() == '1010' ? 'Cash' : 'Bank',
      frequency: json['frequency']?.toString() ?? 'MONTHLY',
      lastExpenseDate: _toDate(json['lastRunDate']),
      nextExpenseDate: _toDate(json['nextDueDate']),
      status: json['isActive'] == false ? 'Paused' : 'Active',
    );
  }
}

class CustomerModel {
  final String id;
  String name;
  String category; // CUSTOMER | CORPORATE | TAB
  String legalName;
  String email;
  String phone;
  String crNumber;
  String vatNumber;
  String address;
  String notes;
  double receivablesBalance;
  double payablesBalance;
  double outstandingBalance;
  String status;
  final DateTime createdAt;

  CustomerModel({
    required this.id,
    required this.name,
    this.category = 'CUSTOMER',
    this.legalName = '',
    required this.email,
    required this.phone,
    required this.crNumber,
    required this.vatNumber,
    this.address = '',
    this.notes = '',
    this.receivablesBalance = 0.0,
    this.payablesBalance = 0.0,
    this.outstandingBalance = 0.0,
    this.status = 'Active',
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  String get categoryDisplayLabel => switch (category.toUpperCase()) {
        'CORPORATE' => 'Corporate',
        'TAB' => 'Tabs',
        _ => 'Customer',
      };

  factory CustomerModel.fromJson(Map<String, dynamic> json) => CustomerModel(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        category: (json['category'] ?? 'CUSTOMER').toString().toUpperCase(),
        legalName: json['legalName']?.toString() ?? json['name']?.toString() ?? '',
        email: json['email']?.toString() ?? '',
        phone: json['phone']?.toString() ?? '',
        crNumber: json['crNumber']?.toString() ?? '',
        vatNumber: json['vatNumber']?.toString() ?? '',
        address: json['address']?.toString() ?? '',
        notes: json['notes']?.toString() ?? '',
        receivablesBalance: _toDouble(json['receivablesBalance']),
        payablesBalance: _toDouble(json['payablesBalance']),
        outstandingBalance: _toDouble(
          json['outstandingBalance'] ?? json['receivablesBalance'] ?? json['balance'],
        ),
        status: json['isActive'] == false ? 'Inactive' : 'Active',
        createdAt: _toDate(json['createdAt']),
      );
}

class OwnerDashboardSummary {
  final double grossRevenue;
  final double costOfGoodsSold;
  final double grossProfit;
  final double grossMarginPercentage;
  final double operatingExpenses;
  final double netProfit;
  final double netProfitMarginPercentage;
  final double cashOnHand;
  final double bankBalance;
  final double pettyCash;
  final double totalCashLiquidity;
  final double accountsReceivable;
  final double accountsPayable;
  final double vatPayable;
  final double inventoryValuation;
  final int salesCount;
  final double grossSales;
  final double averageOrderValue;
  final int lowStockItemsCount;
  final Map<String, double> paymentBreakdown;
  final List<Map<String, dynamic>> topSellingProducts;

  OwnerDashboardSummary({
    this.grossRevenue = 0,
    this.costOfGoodsSold = 0,
    this.grossProfit = 0,
    this.grossMarginPercentage = 0,
    this.operatingExpenses = 0,
    this.netProfit = 0,
    this.netProfitMarginPercentage = 0,
    this.cashOnHand = 0,
    this.bankBalance = 0,
    this.pettyCash = 0,
    this.totalCashLiquidity = 0,
    this.accountsReceivable = 0,
    this.accountsPayable = 0,
    this.vatPayable = 0,
    this.inventoryValuation = 0,
    this.salesCount = 0,
    this.grossSales = 0,
    this.averageOrderValue = 0,
    this.lowStockItemsCount = 0,
    this.paymentBreakdown = const {},
    this.topSellingProducts = const [],
  });

  factory OwnerDashboardSummary.fromJson(Map<String, dynamic> json) {
    final fin = (json['financialSummary'] is Map) ? json['financialSummary'] as Map<String, dynamic> : const <String, dynamic>{};
    final liq = (json['liquidity'] is Map) ? json['liquidity'] as Map<String, dynamic> : const <String, dynamic>{};
    final sales = (json['salesMetrics'] is Map) ? json['salesMetrics'] as Map<String, dynamic> : const <String, dynamic>{};
    final alerts = (json['inventoryAlerts'] is Map) ? json['inventoryAlerts'] as Map<String, dynamic> : const <String, dynamic>{};

    final Map<String, double> breakdown = {};
    if (sales['paymentBreakdown'] is Map) {
      (sales['paymentBreakdown'] as Map).forEach((k, v) {
        breakdown[k.toString()] = _toDouble(v);
      });
    }

    final topList = (json['topSellingProducts'] is List)
        ? (json['topSellingProducts'] as List).whereType<Map<String, dynamic>>().toList()
        : <Map<String, dynamic>>[];

    return OwnerDashboardSummary(
      grossRevenue: _toDouble(fin['grossRevenue']),
      costOfGoodsSold: _toDouble(fin['costOfGoodsSold']),
      grossProfit: _toDouble(fin['grossProfit']),
      grossMarginPercentage: _toDouble(fin['grossMarginPercentage']),
      operatingExpenses: _toDouble(fin['operatingExpenses']),
      netProfit: _toDouble(fin['netProfit']),
      netProfitMarginPercentage: _toDouble(fin['netProfitMarginPercentage']),
      cashOnHand: _toDouble(liq['cashOnHand']),
      bankBalance: _toDouble(liq['bankBalance']),
      pettyCash: _toDouble(liq['pettyCash']),
      totalCashLiquidity: _toDouble(liq['totalCashLiquidity']),
      accountsReceivable: _toDouble(liq['accountsReceivable']),
      accountsPayable: _toDouble(liq['accountsPayable']),
      vatPayable: _toDouble(liq['vatPayable']),
      inventoryValuation: _toDouble(liq['inventoryValuation']),
      salesCount: _toInt(sales['salesCount']),
      grossSales: _toDouble(sales['grossSales']),
      averageOrderValue: _toDouble(sales['averageOrderValue']),
      lowStockItemsCount: _toInt(alerts['lowStockItemsCount']),
      paymentBreakdown: breakdown,
      topSellingProducts: topList,
    );
  }
}

class ReleaseManifestModel {
  final String platform;
  final String version;
  final String minRequiredVersion;
  final String severity; // OPTIONAL | RECOMMENDED | CRITICAL
  final int graceHours;
  final String? lockAfterUtc;
  final String downloadUrl;
  final String sha256;
  final String signature;
  final String? releaseNotes;

  ReleaseManifestModel({
    required this.platform,
    required this.version,
    required this.minRequiredVersion,
    required this.severity,
    this.graceHours = 72,
    this.lockAfterUtc,
    required this.downloadUrl,
    required this.sha256,
    required this.signature,
    this.releaseNotes,
  });

  /// Canonical UTF-8 payload matching `buildCanonicalReleasePayload()` on Fastify + sign-release CLI.
  String toCanonicalPayload() {
    return [
      'platform=$platform',
      'version=$version',
      'minRequiredVersion=$minRequiredVersion',
      'severity=$severity',
      'lockAfterUtc=${lockAfterUtc ?? ''}',
      'downloadUrl=$downloadUrl',
      'sha256=${sha256.toLowerCase()}',
    ].join('\n');
  }

  factory ReleaseManifestModel.fromJson(Map<String, dynamic> json) => ReleaseManifestModel(
        platform: json['platform']?.toString() ?? 'windows',
        version: json['version']?.toString() ?? '1.0.0',
        minRequiredVersion: json['minRequiredVersion']?.toString() ?? json['version']?.toString() ?? '1.0.0',
        severity: json['severity']?.toString() ?? 'OPTIONAL',
        graceHours: _toInt(json['graceHours'], 72),
        lockAfterUtc: json['lockAfterUtc']?.toString(),
        downloadUrl: json['downloadUrl']?.toString() ?? '',
        sha256: json['sha256']?.toString() ?? '',
        signature: json['signature']?.toString() ?? '',
        releaseNotes: json['releaseNotes']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'version': version,
        'minRequiredVersion': minRequiredVersion,
        'severity': severity,
        'graceHours': graceHours,
        'lockAfterUtc': lockAfterUtc,
        'downloadUrl': downloadUrl,
        'sha256': sha256,
        'signature': signature,
        'releaseNotes': releaseNotes,
      };
}
