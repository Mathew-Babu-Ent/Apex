// Clean domain models matching Apex Fastify + Prisma PostgreSQL API payloads.
// Completely replaces static demo fixtures with typed JSON parsers and serializers.
import '../config/app_config.dart';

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
  final String? tosAcceptedVersion;

  AuthUserModel({
    required this.id,
    required this.email,
    required this.fullName,
    this.isMfaEnabled = false,
    this.tosAcceptedVersion,
  });

  bool get hasAcceptedCurrentTerms =>
      tosAcceptedVersion == AppConfig.defaultAppVersion;

  factory AuthUserModel.fromJson(Map<String, dynamic> json) => AuthUserModel(
        id: json['id']?.toString() ?? '',
        email: json['email']?.toString() ?? '',
        fullName: json['fullName']?.toString() ?? json['name']?.toString() ?? 'User',
        isMfaEnabled: json['isMfaEnabled'] == true,
        tosAcceptedVersion: json['tosAcceptedVersion']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'fullName': fullName,
        'isMfaEnabled': isMfaEnabled,
        'tosAcceptedVersion': tosAcceptedVersion,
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
  final int fiscalYearStartMonth;
  final int fiscalYearStartDay;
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
    this.fiscalYearStartMonth = 1,
    this.fiscalYearStartDay = 1,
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
        fiscalYearStartMonth: _toInt(json['fiscalYearStartMonth'], 1).clamp(1, 12),
        fiscalYearStartDay: _toInt(json['fiscalYearStartDay'], 1).clamp(1, 31),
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
        'fiscalYearStartMonth': fiscalYearStartMonth,
        'fiscalYearStartDay': fiscalYearStartDay,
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'priority': priority,
        'colorHex': colorHex,
        'isSystem': isSystem,
        'memberCount': memberCount,
        'permissions': permissions,
      };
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
      id: (json['membershipId'] ?? json['id'] ?? '').toString(),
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'userId': userId,
        'fullName': name,
        'email': email,
        'status': status,
        'roleIds': roleIds,
        'joinedAt': joinedDate.toIso8601String(),
        'lastActive': lastActive,
      };
}

class ProductModel {
  final String id;
  String name;
  String? description;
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
  bool? _isActive;
  bool get isActive => _isActive ?? true;
  set isActive(bool value) => _isActive = value;
  final DateTime createdAt;

  ProductModel({
    required this.id,
    required this.name,
    this.description,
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
    bool isActive = true,
    DateTime? createdAt,
    // ignore: prefer_initializing_formals
  })  : _isActive = isActive,
        createdAt = createdAt ?? DateTime.now();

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
        description: json['description']?.toString(),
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
        isActive: json['isActive'] != false,
        createdAt: _toDate(json['createdAt']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (description != null) 'description': description,
        'sku': sku,
        'barcode': barcode,
        'category': category,
        if (categoryId != null) 'categoryId': categoryId,
        'purchaseCost': purchaseCost,
        'sellingPrice': sellingPrice,
        'stockQuantity': stockQuantity,
        'reorderThreshold': reorderThreshold,
        'unit': unit,
        'taxRate': taxRate,
        if (remindAt != null) 'remindAt': remindAt!.toIso8601String(),
        'isActive': isActive,
        'createdAt': createdAt.toIso8601String(),
      };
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
  final DateTime createdAt;

  SupplierModel({
    required this.id,
    required this.name,
    this.contactPerson,
    this.email,
    this.phone,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  factory SupplierModel.fromJson(Map<String, dynamic> json) => SupplierModel(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        contactPerson: json['contactPerson']?.toString(),
        email: json['email']?.toString(),
        phone: json['phone']?.toString(),
        createdAt: _toDate(json['createdAt']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (contactPerson != null) 'contactPerson': contactPerson,
        if (email != null) 'email': email,
        if (phone != null) 'phone': phone,
        'createdAt': createdAt.toIso8601String(),
      };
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
  double get normalizedTaxRate => product.taxRate > 1.0 ? product.taxRate / 100.0 : product.taxRate;
  double get vatAmount => lineSubtotal * normalizedTaxRate;
  double get lineTotal => lineSubtotal + vatAmount;
}

class AccountModel {
  final String id;
  final String code;
  String name;
  String category;
  final String? parentCode;
  final String? groupId;
  final String? groupName;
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
    this.groupId,
    this.groupName,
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
    final grp = json['group'] is Map ? json['group'] as Map<String, dynamic> : null;
    return AccountModel(
      id: json['id']?.toString() ?? 'ACC-${json['code']}',
      code: json['code']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      category: categoryLabel,
      parentCode: json['parentCode']?.toString(),
      groupId: json['groupId']?.toString() ?? grp?['id']?.toString(),
      groupName: grp?['name']?.toString(),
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
  final String? partyId;
  final String? partyName;
  final String? partyLedgerId;
  final String? partyLedgerCode;

  JournalLineModel({
    this.accountId = '',
    required this.accountCode,
    required this.accountName,
    required this.debit,
    required this.credit,
    this.description = '',
    this.partyId,
    this.partyName,
    this.partyLedgerId,
    this.partyLedgerCode,
  });

  factory JournalLineModel.fromJson(Map<String, dynamic> json) {
    final acc = json['account'] is Map ? json['account'] as Map<String, dynamic> : const <String, dynamic>{};
    final party = json['party'] is Map ? json['party'] as Map<String, dynamic> : null;
    final pl = json['partyLedger'] is Map ? json['partyLedger'] as Map<String, dynamic> : null;
    return JournalLineModel(
      accountId: json['accountId']?.toString() ?? acc['id']?.toString() ?? '',
      accountCode: (json['accountCode'] ?? acc['code'] ?? '').toString(),
      accountName: (json['accountName'] ?? acc['name'] ?? '').toString(),
      debit: _toDouble(json['debit']),
      credit: _toDouble(json['credit']),
      description: json['description']?.toString() ?? '',
      partyId: json['partyId']?.toString() ?? party?['id']?.toString(),
      partyName: json['partyName']?.toString() ?? party?['name']?.toString(),
      partyLedgerId: json['partyLedgerId']?.toString() ?? pl?['id']?.toString(),
      partyLedgerCode: pl?['code']?.toString(),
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
  final String entityType;
  final String relatedRecord;
  final String result;
  final Map<String, dynamic>? previousState;
  final Map<String, dynamic>? newState;

  ActivityLogModel({
    required this.id,
    required this.timestamp,
    required this.memberName,
    required this.action,
    required this.category,
    this.entityType = '',
    required this.relatedRecord,
    required this.result,
    this.previousState,
    this.newState,
  });

  static String _mapCategory(String rawEntityType, String rawAction) {
    final et = rawEntityType.toLowerCase();
    final act = rawAction.toLowerCase();
    if (et.contains('product') || et.contains('stock') || et.contains('category') || act.contains('stock') || act.contains('product')) {
      return 'Inventory';
    }
    if (et.contains('invoice') || et.contains('sale') || et.contains('estimate') || et.contains('creditnote') || et.contains('delivery') || et.contains('customer') || act.contains('sale') || act.contains('invoice')) {
      return 'Sales';
    }
    if (et.contains('journal') || et.contains('account') || et.contains('purchase') || et.contains('bill') || et.contains('expense') || et.contains('vendor') || et.contains('reconcil') || et.contains('voucher') || act.contains('journal') || act.contains('bill') || act.contains('expense')) {
      return 'Accounting';
    }
    if (et.contains('user') || et.contains('role') || et.contains('member') || et.contains('company') || et.contains('auth') || act.contains('login') || act.contains('role') || act.contains('member') || act.contains('mfa')) {
      return 'Administration';
    }
    return rawEntityType.isNotEmpty ? rawEntityType : 'System';
  }

  static String _buildReadableRecord(
    String fallbackId,
    Map<String, dynamic>? prev,
    Map<String, dynamic>? next,
  ) {
    final parts = <String>[];
    String? pick(String key) =>
        next?[key]?.toString().trim().isNotEmpty == true
            ? next![key].toString().trim()
            : (prev?[key]?.toString().trim().isNotEmpty == true ? prev![key].toString().trim() : null);

    final docRef = pick('invoiceNumber') ??
        pick('receiptNumber') ??
        pick('creditNoteNumber') ??
        pick('vendorCreditNumber') ??
        pick('billNumber') ??
        pick('estimateNumber') ??
        pick('entryNumber') ??
        pick('reversalEntryNumber') ??
        pick('sku') ??
        pick('name') ??
        pick('email');
    if (docRef != null) parts.add(docRef);

    final qty = prev?['quantity'] ?? next?['quantity'];
    if (qty != null) parts.add('Qty: $qty');

    final restored = next?['restoredStock'];
    if (restored != null) parts.add('Stock -> $restored');

    final amt = next?['totalAmount'] ?? next?['total'] ?? next?['amount'] ?? prev?['totalCost'];
    if (amt != null) {
      final parsed = double.tryParse(amt.toString());
      if (parsed != null) parts.add('BHD ${parsed.toStringAsFixed(3)}');
    }

    final reason = pick('reason');
    if (reason != null && reason.isNotEmpty) parts.add('Reason: $reason');

    if (parts.isNotEmpty) return parts.join(' • ');
    if (fallbackId.length > 12 && fallbackId.contains('-')) {
      return '#${fallbackId.substring(0, 8)}';
    }
    return fallbackId.isNotEmpty ? fallbackId : '—';
  }

  factory ActivityLogModel.fromJson(Map<String, dynamic> json) {
    final user = json['user'] is Map ? json['user'] as Map<String, dynamic> : null;
    final prev = json['previousState'] is Map ? Map<String, dynamic>.from(json['previousState'] as Map) : null;
    final next = json['newState'] is Map ? Map<String, dynamic>.from(json['newState'] as Map) : null;
    final rawAction = json['action']?.toString() ?? '';
    final rawEntityType = json['entityType']?.toString() ?? json['category']?.toString() ?? '';
    final rawEntityId = json['entityId']?.toString() ?? '';
    final explicitRecord = json['relatedRecord']?.toString();
    final upperAct = rawAction.toUpperCase();
    final computedResult = json['result']?.toString() ??
        ((upperAct.contains('FAILED') || upperAct.contains('INVALID') || upperAct.contains('DENIED'))
            ? 'Failed'
            : 'Success');

    return ActivityLogModel(
      id: json['id']?.toString() ?? '',
      timestamp: _toDate(json['createdAt'] ?? json['timestamp']),
      memberName: user?['fullName']?.toString() ?? json['memberName']?.toString() ?? 'System',
      action: rawAction,
      category: _mapCategory(rawEntityType, rawAction),
      entityType: rawEntityType,
      relatedRecord: (explicitRecord != null && explicitRecord.isNotEmpty && !explicitRecord.contains('-'))
          ? explicitRecord
          : _buildReadableRecord(rawEntityId, prev, next),
      result: computedResult,
      previousState: prev,
      newState: next,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'createdAt': timestamp.toIso8601String(),
        'memberName': memberName,
        'action': action,
        'category': category,
        'entityType': entityType.isNotEmpty ? entityType : category,
        'relatedRecord': relatedRecord,
        'result': result,
        if (previousState != null) 'previousState': previousState,
        if (newState != null) 'newState': newState,
      };
}

class InvoiceLineModel {
  String? productId;
  String description;
  String? specifications;
  double quantity;
  double unitPrice;
  String vatTreatment;

  InvoiceLineModel({
    this.productId,
    required this.description,
    this.specifications,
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
      productId: json['productId']?.toString(),
      description: json['description']?.toString() ?? '',
      specifications: json['specifications']?.toString(),
      quantity: _toDouble(json['quantity'], 1),
      unitPrice: _toDouble(json['unitPrice']),
      vatTreatment: rate > 0 ? 'standard' : 'zero',
    );
  }

  Map<String, dynamic> toJson() => {
        if (productId != null) 'productId': productId,
        'description': description,
        if (specifications != null && specifications!.trim().isNotEmpty) 'specifications': specifications,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'vatTreatment': vatTreatment,
        'taxRate': vatRate,
      };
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
  double creditedAmount;
  String status;
  List<InvoiceLineModel> lines;
  String notes;
  final String? orderNumber;
  final String? subject;
  final String paymentTerms;
  final String templateFamily;
  final bool isTaxInclusive;
  final String? customerNotes;
  final String? termsAndConditions;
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
    this.creditedAmount = 0.0,
    required this.status,
    this.lines = const [],
    this.notes = '',
    this.orderNumber,
    this.subject,
    this.paymentTerms = 'Due on Receipt',
    this.templateFamily = 'APEX_MODERN',
    this.isTaxInclusive = false,
    this.customerNotes,
    this.termsAndConditions,
    this.isReadOnlyEntry = false,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? issueDate;

  double get balanceDue => (totalAmount - paidAmount - creditedAmount).clamp(0.0, double.infinity);

  /// True when the user opted to track/display a payment due date on this invoice.
  bool get hasDueDate => paymentTerms.toUpperCase() != 'NO_DUE_DATE';

  /// Normalizes backend enum status strings (`PAID`, `ISSUED`, `CANCELLED`, etc.) to UI labels.
  static String normalizeDisplayStatus(String raw) {
    switch (raw.trim().toUpperCase()) {
      case 'PAID':
        return 'Paid';
      case 'PARTIALLY_PAID':
      case 'PARTIAL':
        return 'Partial';
      case 'OVERDUE':
        return 'Overdue';
      case 'CANCELLED':
        return 'Cancelled';
      case 'DRAFT':
        return 'Draft';
      default:
        return 'Issued';
    }
  }

  factory InvoiceModel.fromJson(Map<String, dynamic> json) {
    final cust = json['customer'] is Map ? json['customer'] as Map<String, dynamic> : null;
    final linesRaw = json['lines'] is List
        ? (json['lines'] as List).whereType<Map<String, dynamic>>().map(InvoiceLineModel.fromJson).toList()
        : <InvoiceLineModel>[];
    final displayStatus = normalizeDisplayStatus((json['status'] ?? 'ISSUED').toString());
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
      creditedAmount: _toDouble(json['creditedAmount']),
      status: displayStatus,
      lines: linesRaw,
      notes: json['notes']?.toString() ?? '',
      orderNumber: json['orderNumber']?.toString(),
      subject: json['subject']?.toString(),
      paymentTerms: json['paymentTerms']?.toString() ?? 'Due on Receipt',
      templateFamily: json['templateFamily']?.toString() ?? 'APEX_MODERN',
      isTaxInclusive: json['isTaxInclusive'] == true,
      customerNotes: json['customerNotes']?.toString(),
      termsAndConditions: json['termsAndConditions']?.toString(),
      isReadOnlyEntry: json['isReadOnlyEntry'] == true,
      createdAt: _toDate(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'invoiceNumber': invoiceNumber,
        'invoiceType': invoiceType,
        'categoryLabel': categoryLabel,
        if (customerId != null) 'customerId': customerId,
        'customerName': customerName,
        'issueDate': issueDate.toIso8601String(),
        'dueDate': dueDate.toIso8601String(),
        'subtotal': subtotal,
        'taxAmount': taxAmount,
        'totalAmount': totalAmount,
        'paidAmount': paidAmount,
        'creditedAmount': creditedAmount,
        'status': status,
        'lines': lines.map((l) => l.toJson()).toList(),
        'notes': notes,
        if (orderNumber != null) 'orderNumber': orderNumber,
        if (subject != null) 'subject': subject,
        'paymentTerms': paymentTerms,
        'templateFamily': templateFamily,
        'isTaxInclusive': isTaxInclusive,
        if (customerNotes != null) 'customerNotes': customerNotes,
        if (termsAndConditions != null) 'termsAndConditions': termsAndConditions,
        'isReadOnlyEntry': isReadOnlyEntry,
        'createdAt': createdAt.toIso8601String(),
      };

  InvoiceModel copyWith({
    String? id,
    String? invoiceNumber,
    String? invoiceType,
    String? categoryLabel,
    String? customerId,
    String? customerName,
    DateTime? issueDate,
    DateTime? dueDate,
    double? subtotal,
    double? taxAmount,
    double? totalAmount,
    double? paidAmount,
    double? creditedAmount,
    String? status,
    List<InvoiceLineModel>? lines,
    String? notes,
    String? orderNumber,
    String? subject,
    String? paymentTerms,
    String? templateFamily,
    bool? isTaxInclusive,
    String? customerNotes,
    String? termsAndConditions,
    bool? isReadOnlyEntry,
    DateTime? createdAt,
  }) {
    return InvoiceModel(
      id: id ?? this.id,
      invoiceNumber: invoiceNumber ?? this.invoiceNumber,
      invoiceType: invoiceType ?? this.invoiceType,
      categoryLabel: categoryLabel ?? this.categoryLabel,
      customerId: customerId ?? this.customerId,
      customerName: customerName ?? this.customerName,
      issueDate: issueDate ?? this.issueDate,
      dueDate: dueDate ?? this.dueDate,
      subtotal: subtotal ?? this.subtotal,
      taxAmount: taxAmount ?? this.taxAmount,
      totalAmount: totalAmount ?? this.totalAmount,
      paidAmount: paidAmount ?? this.paidAmount,
      creditedAmount: creditedAmount ?? this.creditedAmount,
      status: status ?? this.status,
      lines: lines ?? this.lines,
      notes: notes ?? this.notes,
      orderNumber: orderNumber ?? this.orderNumber,
      subject: subject ?? this.subject,
      paymentTerms: paymentTerms ?? this.paymentTerms,
      templateFamily: templateFamily ?? this.templateFamily,
      isTaxInclusive: isTaxInclusive ?? this.isTaxInclusive,
      customerNotes: customerNotes ?? this.customerNotes,
      termsAndConditions: termsAndConditions ?? this.termsAndConditions,
      isReadOnlyEntry: isReadOnlyEntry ?? this.isReadOnlyEntry,
      createdAt: createdAt ?? this.createdAt,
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'productId': productId,
        'product': {
          'id': productId,
          'name': productName,
          'sku': productSku,
        },
        'productName': productName,
        'timestamp': date.toIso8601String(),
        'movementType': type,
        'quantity': quantity,
        'costPerUnit': costPerUnit,
        'totalCost': totalCost,
        'paymentMethod': paymentMethod,
        'cashAmount': cashAmount,
        'bankAmount': bankAmount,
        'creditAmount': creditAmount,
        'referenceId': reference,
        'createdBy': {'fullName': recordedBy},
        if (supplierId != null) 'supplierId': supplierId,
        'supplier': {
          'id': supplierId,
          'name': supplierName,
          'contactPerson': supplierContactPerson,
          'phone': supplierPhone,
          'email': supplierEmail,
        },
        if (journalEntryId != null) 'journalEntryId': journalEntryId,
        if (journalEntryNumber != null) 'journalEntryNumber': journalEntryNumber,
        'hasReceipt': hasReceipt,
        if (receiptPhotoName != null) 'receiptFileName': receiptPhotoName,
        if (note != null) 'note': note,
        'createdAt': createdAt.toIso8601String(),
      };
}

class PurchaseBillItemModel {
  String? productId;
  String description;
  String? specifications;
  double quantity;
  double unitCost;
  double taxRate;

  PurchaseBillItemModel({
    this.productId,
    required this.description,
    this.specifications,
    required this.quantity,
    required this.unitCost,
    this.taxRate = 0.10,
  });

  double get netAmount => quantity * unitCost;
  double get taxAmount => netAmount * taxRate;
  double get totalAmount => netAmount + taxAmount;

  factory PurchaseBillItemModel.fromJson(Map<String, dynamic> json) {
    final rawRate = _toDouble(json['taxRate'], 0.10);
    return PurchaseBillItemModel(
      productId: json['productId']?.toString(),
      description: json['description']?.toString() ?? '',
      specifications: json['specifications']?.toString(),
      quantity: _toDouble(json['quantity'], 1),
      unitCost: _toDouble(json['unitPrice'] ?? json['unitCost']),
      taxRate: rawRate > 1.0 ? rawRate / 100.0 : rawRate,
    );
  }

  Map<String, dynamic> toJson() => {
        if (productId != null) 'productId': productId,
        'description': description,
        if (specifications != null) 'specifications': specifications,
        'quantity': quantity,
        'unitCost': unitCost,
        'taxRate': taxRate,
      };
}

class PurchaseBillModel {
  final String id;
  final String billNumber;
  final String? supplierId;
  final String? partyId;
  final String? journalEntryId;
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
  double creditedAmount;
  String status;
  String paymentSource;
  String fundingSource;
  String? fundedByUserId;
  String? fundedByPartyId;
  String? fundedByLabel;
  String? reimbursementStatus;
  double reimbursedAmount;
  String category;
  List<PurchaseBillItemModel> items;
  String notes;
  final DateTime createdAt;

  PurchaseBillModel({
    required this.id,
    required this.billNumber,
    this.supplierId,
    this.partyId,
    this.journalEntryId,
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
    this.creditedAmount = 0.0,
    required this.status,
    required this.paymentSource,
    this.fundingSource = 'CREDIT',
    this.fundedByUserId,
    this.fundedByPartyId,
    this.fundedByLabel,
    this.reimbursementStatus,
    this.reimbursedAmount = 0.0,
    required this.category,
    required this.items,
    this.notes = '',
    DateTime? createdAt,
  }) : createdAt = createdAt ?? billDate;

  double get balanceDue => (totalAmount - paidAmount - creditedAmount).clamp(0.0, double.infinity);

  factory PurchaseBillModel.fromJson(Map<String, dynamic> json) {
    final sup = json['supplier'] is Map ? json['supplier'] as Map<String, dynamic> : null;
    final itemsRaw = json['items'] is List
        ? (json['items'] as List).whereType<Map<String, dynamic>>().map(PurchaseBillItemModel.fromJson).toList()
        : <PurchaseBillItemModel>[];
    final rawStatus = (json['status'] ?? 'PENDING').toString().toUpperCase();
    final displayStatus = switch (rawStatus) {
      'PAID' => 'Paid',
      'PARTIAL' => 'Partial',
      'OVERDUE' => 'Overdue',
      'CANCELLED' => 'Cancelled',
      _ => 'Pending',
    };
    return PurchaseBillModel(
      id: json['id']?.toString() ?? '',
      billNumber: json['billNumber']?.toString() ?? '',
      supplierId: json['supplierId']?.toString() ?? sup?['id']?.toString(),
      partyId: json['partyId']?.toString() ?? sup?['partyId']?.toString(),
      journalEntryId: json['journalEntryId']?.toString(),
      vendorName: sup?['contactPerson']?.toString() ?? sup?['name']?.toString() ?? json['vendorName']?.toString() ?? 'Supplier',
      vendorCompany: sup?['name']?.toString() ?? 'Supplier',
      vendorPhone: sup?['phone']?.toString() ?? '—',
      vendorEmail: sup?['email']?.toString() ?? '—',
      billDate: _toDate(json['billDate']),
      dueDate: _toDate(json['dueDate']),
      subtotal: _toDouble(json['subtotal']),
      taxAmount: _toDouble(json['taxAmount']),
      totalAmount: _toDouble(json['totalAmount'] ?? json['total']),
      paidAmount: _toDouble(json['paidAmount'] ?? json['amountPaid']),
      creditedAmount: _toDouble(json['creditedAmount']),
      status: displayStatus,
      paymentSource: json['paymentSource']?.toString() ?? 'Bank',
      fundingSource: json['fundingSource']?.toString() ?? json['paymentSource']?.toString() ?? 'CREDIT',
      fundedByUserId: json['fundedByUserId']?.toString(),
      fundedByPartyId: json['fundedByPartyId']?.toString(),
      fundedByLabel: json['fundedByLabel']?.toString(),
      reimbursementStatus: json['reimbursementStatus']?.toString(),
      reimbursedAmount: _toDouble(json['reimbursedAmount']),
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
  final String? defaultAccountCode;
  final String? defaultAccountName;

  ExpenseCategoryModel({
    required this.id,
    required this.name,
    this.defaultAccountId,
    this.defaultAccountCode,
    this.defaultAccountName,
  });

  factory ExpenseCategoryModel.fromJson(Map<String, dynamic> json) {
    final acc = json['defaultAccount'] is Map ? json['defaultAccount'] as Map<String, dynamic> : null;
    return ExpenseCategoryModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      defaultAccountId: json['defaultAccountId']?.toString() ?? acc?['id']?.toString(),
      defaultAccountCode: json['defaultAccountCode']?.toString() ?? acc?['code']?.toString(),
      defaultAccountName: json['defaultAccountName']?.toString() ?? acc?['name']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (defaultAccountId != null) 'defaultAccountId': defaultAccountId,
        if (defaultAccountCode != null) 'defaultAccountCode': defaultAccountCode,
        if (defaultAccountName != null) 'defaultAccountName': defaultAccountName,
      };
}

class ExpenseModel {
  final String id;
  final String expenseCode;
  String category;
  final String? categoryId;
  final String? supplierId;
  final String? supplierName;
  final String? partyId;
  final String? payeeName;
  String description;
  double amount;
  double taxAmount;
  String paymentSource;
  String fundingSource;
  String? fundedByUserId;
  String? fundedByPartyId;
  String? fundedByLabel;
  String? reimbursementStatus;
  double reimbursedAmount;
  DateTime date;
  DateTime? dueDate;
  double paidAmount;
  double balanceDue;
  String status; // PAID | PARTIALLY_PAID | PENDING | CANCELLED (legacy UNPAID/PARTIAL supported)
  final String loggedBy;
  final String? receiptRef;
  final bool hasReceipt;
  final String? journalEntryNumber;
  final DateTime createdAt;

  bool get isCredit => paymentSource.toLowerCase() == 'credit' || fundingSource.toUpperCase() == 'CREDIT';
  bool get isUnpaid =>
      (isCredit || status.toUpperCase() == 'PENDING' || status.toUpperCase() == 'PARTIALLY_PAID' || status.toUpperCase() == 'UNPAID' || status.toUpperCase() == 'PARTIAL') &&
      balanceDue > 0.0005 &&
      status.toUpperCase() != 'PAID' &&
      status.toUpperCase() != 'CANCELLED';

  ExpenseModel({
    required this.id,
    required this.expenseCode,
    required this.category,
    this.categoryId,
    this.supplierId,
    this.supplierName,
    this.partyId,
    this.payeeName,
    required this.description,
    required this.amount,
    this.taxAmount = 0.0,
    required this.paymentSource,
    this.fundingSource = 'BANK_TRANSFER',
    this.fundedByUserId,
    this.fundedByPartyId,
    this.fundedByLabel,
    this.reimbursementStatus,
    this.reimbursedAmount = 0.0,
    required this.date,
    this.dueDate,
    double? paidAmount,
    double? balanceDue,
    String? status,
    required this.loggedBy,
    this.receiptRef,
    this.hasReceipt = false,
    this.journalEntryNumber,
    DateTime? createdAt,
  })  : createdAt = createdAt ?? date,
        paidAmount = paidAmount ?? (paymentSource.toLowerCase() == 'credit' ? 0.0 : amount + taxAmount),
        balanceDue = balanceDue ?? (paymentSource.toLowerCase() == 'credit' ? amount + taxAmount : 0.0),
        status = status ?? (paymentSource.toLowerCase() == 'credit' ? 'PENDING' : 'PAID');

  factory ExpenseModel.fromJson(Map<String, dynamic> json) {
    final cat = json['category'] is Map ? json['category'] as Map<String, dynamic> : null;
    final sup = json['supplier'] is Map ? json['supplier'] as Map<String, dynamic> : null;
    final je = json['journalEntry'] is Map ? json['journalEntry'] as Map<String, dynamic> : null;
    final methodRaw = (json['fundingSource'] ?? json['paymentMethod'] ?? 'BANK_TRANSFER').toString().toUpperCase();
    final payLabel = switch (methodRaw) {
      'CREDIT' => 'Credit',
      'CASH' => 'Cash',
      'PETTY_CASH' => 'Petty Cash',
      'EMPLOYEE_REIMBURSABLE' => 'Employee',
      'SHAREHOLDER_LOAN' => 'Shareholder',
      'OWNER_CAPITAL' => 'Owner Capital',
      _ => 'Bank',
    };
    final recName = json['receiptFileName']?.toString() ?? json['receiptUrl']?.toString();
    final totalVal = _toDouble(json['total'] ?? json['amount']);
    final isCredit = methodRaw == 'CREDIT';
    final paidVal = json['paidAmount'] != null ? _toDouble(json['paidAmount']) : (isCredit ? 0.0 : totalVal);
    final balanceVal = json['balanceDue'] != null
        ? _toDouble(json['balanceDue'])
        : (isCredit ? (totalVal - paidVal).clamp(0.0, double.infinity) : 0.0);
    final rawStatus = json['status']?.toString().toUpperCase();
    final resolvedStatus = (rawStatus != null && rawStatus.isNotEmpty)
        ? rawStatus
        : (isCredit ? (balanceVal <= 0.0005 ? 'PAID' : (paidVal > 0.0005 ? 'PARTIALLY_PAID' : 'PENDING')) : 'PAID');

    return ExpenseModel(
      id: json['id']?.toString() ?? '',
      expenseCode: json['expenseNumber']?.toString() ??
          json['expenseCode']?.toString() ??
          'EXP-${(json['id']?.toString() ?? '').padRight(6).substring(0, 6).trim().toUpperCase()}',
      category: cat?['name']?.toString() ?? json['categoryName']?.toString() ?? 'Other',
      categoryId: json['categoryId']?.toString() ?? cat?['id']?.toString(),
      supplierId: json['supplierId']?.toString() ?? sup?['id']?.toString(),
      supplierName: sup?['name']?.toString() ?? json['supplierName']?.toString(),
      partyId: json['partyId']?.toString(),
      payeeName: json['payeeName']?.toString(),
      description: json['description']?.toString() ?? '',
      amount: _toDouble(json['amount'] ?? json['total']),
      taxAmount: _toDouble(json['taxAmount']),
      paymentSource: payLabel,
      fundingSource: methodRaw,
      fundedByUserId: json['fundedByUserId']?.toString(),
      fundedByPartyId: json['fundedByPartyId']?.toString(),
      fundedByLabel: json['fundedByLabel']?.toString(),
      reimbursementStatus: json['reimbursementStatus']?.toString(),
      reimbursedAmount: _toDouble(json['reimbursedAmount']),
      date: _toDate(json['expenseDate'] ?? json['date'] ?? json['createdAt']),
      dueDate: json['dueDate'] != null ? DateTime.tryParse(json['dueDate'].toString()) : null,
      paidAmount: paidVal,
      balanceDue: balanceVal,
      status: resolvedStatus,
      loggedBy: json['fundedByLabel']?.toString() ?? sup?['name']?.toString() ?? json['payeeName']?.toString() ?? json['vendorName']?.toString() ?? 'Staff',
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'category': {'name': category},
        'description': description,
        'amount': amount,
        'paymentAccountCode': paymentSource == 'Cash' ? '1010' : '1020',
        'frequency': frequency,
        'lastRunDate': lastExpenseDate.toIso8601String(),
        'nextDueDate': nextExpenseDate.toIso8601String(),
        'isActive': status != 'Paused',
      };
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
    // Backend GET /analytics/owner-dashboard wraps payload under { "dashboard": { ... } };
    // unwrap while preserving flat-JSON compatibility for unit mocks and local summaries.
    final payload = (json['dashboard'] is Map<String, dynamic>)
        ? json['dashboard'] as Map<String, dynamic>
        : (json['dashboard'] is Map)
            ? Map<String, dynamic>.from(json['dashboard'] as Map)
            : json;
    final fin = (payload['financialSummary'] is Map)
        ? Map<String, dynamic>.from(payload['financialSummary'] as Map)
        : const <String, dynamic>{};
    final liq = (payload['liquidity'] is Map)
        ? Map<String, dynamic>.from(payload['liquidity'] as Map)
        : const <String, dynamic>{};
    final sales = (payload['salesMetrics'] is Map)
        ? Map<String, dynamic>.from(payload['salesMetrics'] as Map)
        : const <String, dynamic>{};
    final alerts = (payload['inventoryAlerts'] is Map)
        ? Map<String, dynamic>.from(payload['inventoryAlerts'] as Map)
        : const <String, dynamic>{};

    final Map<String, double> breakdown = {};
    if (sales['paymentBreakdown'] is Map) {
      (sales['paymentBreakdown'] as Map).forEach((k, v) {
        // Backend returns { count, total } objects per method; local/legacy shapes may pass a number.
        final totalVal = (v is Map) ? _toDouble(v['total'] ?? v['amount']) : _toDouble(v);
        if (totalVal > 0) {
          breakdown[k.toString()] = totalVal;
        }
      });
    }

    final topList = (payload['topSellingProducts'] is List)
        ? (payload['topSellingProducts'] as List).whereType<Map<String, dynamic>>().toList()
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

class CreditNoteItemModel {
  final String? productId;
  final String description;
  final String? specifications;
  final double quantity;
  final double unitPrice;
  final double taxRate;
  final double taxAmount;
  final double totalAmount;

  CreditNoteItemModel({
    this.productId,
    required this.description,
    this.specifications,
    required this.quantity,
    required this.unitPrice,
    this.taxRate = 0.10,
    double? taxAmount,
    double? totalAmount,
  })  : taxAmount = taxAmount ?? (quantity * unitPrice * taxRate),
        totalAmount = totalAmount ?? (quantity * unitPrice * (1 + taxRate));

  double get netAmount => quantity * unitPrice;

  factory CreditNoteItemModel.fromJson(Map<String, dynamic> json) {
    final rawRate = _toDouble(json['taxRate'], 0.10);
    return CreditNoteItemModel(
      productId: json['productId']?.toString(),
      description: json['description']?.toString() ?? '',
      specifications: json['specifications']?.toString(),
      quantity: _toDouble(json['quantity'], 1),
      unitPrice: _toDouble(json['unitPrice']),
      taxRate: rawRate > 1.0 ? rawRate / 100.0 : rawRate,
      taxAmount: _toDouble(json['taxAmount']),
      totalAmount: _toDouble(json['totalAmount']),
    );
  }

  Map<String, dynamic> toJson() => {
        if (productId != null) 'productId': productId,
        'description': description,
        if (specifications != null && specifications!.trim().isNotEmpty) 'specifications': specifications,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'taxRate': taxRate,
        'taxAmount': taxAmount,
        'totalAmount': totalAmount,
      };
}

class CreditNoteModel {
  final String id;
  final String creditNoteNumber;
  final String? invoiceId;
  final String? invoiceNumber;
  final String? customerId;
  final String customerName;
  final DateTime issueDate;
  final String? reason;
  final String? notes;
  final String templateFamily;
  final double subtotal;
  final double taxAmount;
  final double totalAmount;
  final double appliedAmount;
  final bool restockItems;
  final String status; // ISSUED, PARTIALLY_APPLIED, APPLIED, VOID
  final String? journalEntryNumber;
  final List<CreditNoteItemModel> items;
  final DateTime createdAt;

  CreditNoteModel({
    required this.id,
    required this.creditNoteNumber,
    this.invoiceId,
    this.invoiceNumber,
    this.customerId,
    required this.customerName,
    required this.issueDate,
    this.reason,
    this.notes,
    this.templateFamily = 'APEX_MODERN',
    required this.subtotal,
    required this.taxAmount,
    required this.totalAmount,
    this.appliedAmount = 0.0,
    this.restockItems = false,
    required this.status,
    this.journalEntryNumber,
    this.items = const [],
    DateTime? createdAt,
  }) : createdAt = createdAt ?? issueDate;

  double get remainingCredit => (totalAmount - appliedAmount).clamp(0.0, double.infinity);

  String get displayStatus => switch (status.toUpperCase()) {
        'APPLIED' => 'Applied',
        'PARTIALLY_APPLIED' => 'Partial',
        'VOID' => 'Void',
        _ => 'Issued',
      };

  factory CreditNoteModel.fromJson(Map<String, dynamic> json) {
    final cust = json['customer'] is Map ? json['customer'] as Map<String, dynamic> : null;
    final inv = json['invoice'] is Map ? json['invoice'] as Map<String, dynamic> : null;
    final je = json['journalEntry'] is Map ? json['journalEntry'] as Map<String, dynamic> : null;
    final itemsRaw = json['items'] is List
        ? (json['items'] as List).whereType<Map<String, dynamic>>().map(CreditNoteItemModel.fromJson).toList()
        : <CreditNoteItemModel>[];

    return CreditNoteModel(
      id: json['id']?.toString() ?? '',
      creditNoteNumber: json['creditNoteNumber']?.toString() ?? '',
      invoiceId: json['invoiceId']?.toString() ?? inv?['id']?.toString(),
      invoiceNumber: inv?['invoiceNumber']?.toString() ?? json['invoiceNumber']?.toString(),
      customerId: json['customerId']?.toString() ?? cust?['id']?.toString(),
      customerName: cust?['name']?.toString() ?? json['customerName']?.toString() ?? 'Walk-in Customer',
      issueDate: _toDate(json['issueDate']),
      reason: json['reason']?.toString(),
      notes: json['notes']?.toString(),
      templateFamily: json['templateFamily']?.toString() ?? 'APEX_MODERN',
      subtotal: _toDouble(json['subtotal']),
      taxAmount: _toDouble(json['taxAmount']),
      totalAmount: _toDouble(json['totalAmount']),
      appliedAmount: _toDouble(json['appliedAmount']),
      restockItems: json['restockItems'] == true,
      status: (json['status'] ?? 'ISSUED').toString().toUpperCase(),
      journalEntryNumber: json['journalEntryNumber']?.toString() ?? je?['entryNumber']?.toString(),
      items: itemsRaw,
      createdAt: _toDate(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'creditNoteNumber': creditNoteNumber,
        if (invoiceId != null) 'invoiceId': invoiceId,
        if (invoiceNumber != null) 'invoiceNumber': invoiceNumber,
        if (customerId != null) 'customerId': customerId,
        'customerName': customerName,
        'issueDate': issueDate.toIso8601String(),
        if (reason != null) 'reason': reason,
        if (notes != null) 'notes': notes,
        'templateFamily': templateFamily,
        'subtotal': subtotal,
        'taxAmount': taxAmount,
        'totalAmount': totalAmount,
        'appliedAmount': appliedAmount,
        'restockItems': restockItems,
        'status': status,
        if (journalEntryNumber != null) 'journalEntryNumber': journalEntryNumber,
        'items': items.map((i) => i.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };
}

class VendorCreditItemModel {
  final String? productId;
  final String description;
  final String? specifications;
  final double quantity;
  final double unitCost;
  final double taxRate;
  final double taxAmount;
  final double totalAmount;

  VendorCreditItemModel({
    this.productId,
    required this.description,
    this.specifications,
    required this.quantity,
    required this.unitCost,
    this.taxRate = 0.10,
    double? taxAmount,
    double? totalAmount,
  })  : taxAmount = taxAmount ?? (quantity * unitCost * taxRate),
        totalAmount = totalAmount ?? (quantity * unitCost * (1 + taxRate));

  double get netAmount => quantity * unitCost;

  factory VendorCreditItemModel.fromJson(Map<String, dynamic> json) {
    final rawRate = _toDouble(json['taxRate'], 0.10);
    return VendorCreditItemModel(
      productId: json['productId']?.toString(),
      description: json['description']?.toString() ?? '',
      specifications: json['specifications']?.toString(),
      quantity: _toDouble(json['quantity'], 1),
      unitCost: _toDouble(json['unitCost'] ?? json['unitPrice']),
      taxRate: rawRate > 1.0 ? rawRate / 100.0 : rawRate,
      taxAmount: _toDouble(json['taxAmount']),
      totalAmount: _toDouble(json['totalAmount']),
    );
  }

  Map<String, dynamic> toJson() => {
        if (productId != null) 'productId': productId,
        'description': description,
        if (specifications != null && specifications!.trim().isNotEmpty) 'specifications': specifications,
        'quantity': quantity,
        'unitCost': unitCost,
        'taxRate': taxRate,
        'taxAmount': taxAmount,
        'totalAmount': totalAmount,
      };
}

class VendorCreditModel {
  final String id;
  final String creditNumber;
  final String? billId;
  final String? billNumber;
  final String supplierId;
  final String supplierName;
  final DateTime issueDate;
  final String? reason;
  final String? notes;
  final double subtotal;
  final double taxAmount;
  final double totalAmount;
  final double appliedAmount;
  final bool reduceStock;
  final String status; // OPEN, PARTIALLY_APPLIED, APPLIED, VOID
  final String? journalEntryNumber;
  final List<VendorCreditItemModel> items;
  final DateTime createdAt;

  VendorCreditModel({
    required this.id,
    required this.creditNumber,
    this.billId,
    this.billNumber,
    required this.supplierId,
    required this.supplierName,
    required this.issueDate,
    this.reason,
    this.notes,
    required this.subtotal,
    required this.taxAmount,
    required this.totalAmount,
    this.appliedAmount = 0.0,
    this.reduceStock = false,
    required this.status,
    this.journalEntryNumber,
    this.items = const [],
    DateTime? createdAt,
  }) : createdAt = createdAt ?? issueDate;

  double get remainingCredit => (totalAmount - appliedAmount).clamp(0.0, double.infinity);

  String get displayStatus => switch (status.toUpperCase()) {
        'APPLIED' => 'Applied',
        'PARTIALLY_APPLIED' => 'Partial',
        'VOID' => 'Void',
        _ => 'Open',
      };

  factory VendorCreditModel.fromJson(Map<String, dynamic> json) {
    final sup = json['supplier'] is Map ? json['supplier'] as Map<String, dynamic> : null;
    final bill = json['bill'] is Map ? json['bill'] as Map<String, dynamic> : null;
    final je = json['journalEntry'] is Map ? json['journalEntry'] as Map<String, dynamic> : null;
    final itemsRaw = json['items'] is List
        ? (json['items'] as List).whereType<Map<String, dynamic>>().map(VendorCreditItemModel.fromJson).toList()
        : <VendorCreditItemModel>[];

    return VendorCreditModel(
      id: json['id']?.toString() ?? '',
      creditNumber: json['creditNumber']?.toString() ?? '',
      billId: json['billId']?.toString() ?? bill?['id']?.toString(),
      billNumber: bill?['billNumber']?.toString() ?? json['billNumber']?.toString(),
      supplierId: json['supplierId']?.toString() ?? sup?['id']?.toString() ?? '',
      supplierName: sup?['name']?.toString() ?? json['supplierName']?.toString() ?? 'Supplier',
      issueDate: _toDate(json['issueDate']),
      reason: json['reason']?.toString(),
      notes: json['notes']?.toString(),
      subtotal: _toDouble(json['subtotal']),
      taxAmount: _toDouble(json['taxAmount']),
      totalAmount: _toDouble(json['totalAmount']),
      appliedAmount: _toDouble(json['appliedAmount']),
      reduceStock: json['reduceStock'] == true,
      status: (json['status'] ?? 'OPEN').toString().toUpperCase(),
      journalEntryNumber: json['journalEntryNumber']?.toString() ?? je?['entryNumber']?.toString(),
      items: itemsRaw,
      createdAt: _toDate(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'creditNumber': creditNumber,
        if (billId != null) 'billId': billId,
        if (billNumber != null) 'billNumber': billNumber,
        'supplierId': supplierId,
        'supplierName': supplierName,
        'issueDate': issueDate.toIso8601String(),
        if (reason != null) 'reason': reason,
        if (notes != null) 'notes': notes,
        'subtotal': subtotal,
        'taxAmount': taxAmount,
        'totalAmount': totalAmount,
        'appliedAmount': appliedAmount,
        'reduceStock': reduceStock,
        'status': status,
        if (journalEntryNumber != null) 'journalEntryNumber': journalEntryNumber,
        'items': items.map((i) => i.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };
}

class EstimateItemModel {
  final String? productId;
  final String description;
  final String? specifications;
  final double quantity;
  final double unitPrice;
  final double discountAmount;
  final double taxRate;
  final double taxAmount;
  final double totalAmount;

  EstimateItemModel({
    this.productId,
    required this.description,
    this.specifications,
    required this.quantity,
    required this.unitPrice,
    this.discountAmount = 0.0,
    this.taxRate = 0.10,
    double? taxAmount,
    double? totalAmount,
  })  : taxAmount = taxAmount ?? ((quantity * unitPrice - discountAmount) * taxRate),
        totalAmount = totalAmount ?? ((quantity * unitPrice - discountAmount) * (1 + taxRate));

  factory EstimateItemModel.fromJson(Map<String, dynamic> json) => EstimateItemModel(
        productId: json['productId']?.toString(),
        description: json['description']?.toString() ?? '',
        specifications: json['specifications']?.toString(),
        quantity: _toDouble(json['quantity'], 1),
        unitPrice: _toDouble(json['unitPrice']),
        discountAmount: _toDouble(json['discountAmount']),
        taxRate: _toDouble(json['taxRate'], 0.10),
        taxAmount: json['taxAmount'] != null ? _toDouble(json['taxAmount']) : null,
        totalAmount: json['totalAmount'] != null ? _toDouble(json['totalAmount']) : null,
      );

  Map<String, dynamic> toJson() => {
        if (productId != null) 'productId': productId,
        'description': description,
        if (specifications != null && specifications!.isNotEmpty) 'specifications': specifications,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'discountAmount': discountAmount,
        'taxRate': taxRate,
        'taxAmount': taxAmount,
        'totalAmount': totalAmount,
      };
}

class EstimateModel {
  final String id;
  final String estimateNumber;
  final String? customerId;
  final String customerName;
  final String? orderNumber;
  final String? subject;
  final DateTime issueDate;
  final DateTime expiryDate;
  final String templateFamily;
  final bool isTaxInclusive;
  final double subtotal;
  final double taxAmount;
  final double totalAmount;
  final String? customerNotes;
  final String? terms;
  final String status; // DRAFT, SENT, ACCEPTED, DECLINED, EXPIRED, CONVERTED
  final String? convertedInvoiceId;
  final List<EstimateItemModel> items;
  final DateTime createdAt;

  EstimateModel({
    required this.id,
    required this.estimateNumber,
    this.customerId,
    required this.customerName,
    this.orderNumber,
    this.subject,
    required this.issueDate,
    required this.expiryDate,
    this.templateFamily = 'APEX_MODERN',
    this.isTaxInclusive = false,
    required this.subtotal,
    required this.taxAmount,
    required this.totalAmount,
    this.customerNotes,
    this.terms,
    required this.status,
    this.convertedInvoiceId,
    this.items = const [],
    DateTime? createdAt,
  }) : createdAt = createdAt ?? issueDate;

  bool get isConverted => status.toUpperCase() == 'CONVERTED' || (convertedInvoiceId?.isNotEmpty ?? false);

  String get displayStatus => switch (status.toUpperCase()) {
        'SENT' => 'Sent',
        'ACCEPTED' => 'Accepted',
        'DECLINED' => 'Declined',
        'EXPIRED' => 'Expired',
        'CONVERTED' => 'Converted',
        _ => 'Draft',
      };

  factory EstimateModel.fromJson(Map<String, dynamic> json) {
    final cust = json['customer'] is Map ? json['customer'] as Map<String, dynamic> : null;
    final itemsRaw = json['items'] is List
        ? (json['items'] as List).whereType<Map<String, dynamic>>().map(EstimateItemModel.fromJson).toList()
        : <EstimateItemModel>[];

    return EstimateModel(
      id: json['id']?.toString() ?? '',
      estimateNumber: json['estimateNumber']?.toString() ?? '',
      customerId: json['customerId']?.toString() ?? cust?['id']?.toString(),
      customerName: cust?['name']?.toString() ?? json['customerName']?.toString() ?? 'Walk-in Customer',
      orderNumber: json['orderNumber']?.toString(),
      subject: json['subject']?.toString(),
      issueDate: _toDate(json['issueDate']),
      expiryDate: _toDate(json['expiryDate']),
      templateFamily: json['templateFamily']?.toString() ?? 'APEX_MODERN',
      isTaxInclusive: json['isTaxInclusive'] == true,
      subtotal: _toDouble(json['subtotal']),
      taxAmount: _toDouble(json['taxAmount']),
      totalAmount: _toDouble(json['totalAmount']),
      customerNotes: json['customerNotes']?.toString(),
      terms: json['terms']?.toString(),
      status: (json['status'] ?? 'DRAFT').toString().toUpperCase(),
      convertedInvoiceId: json['convertedInvoiceId']?.toString(),
      items: itemsRaw,
      createdAt: _toDate(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'estimateNumber': estimateNumber,
        if (customerId != null) 'customerId': customerId,
        'customerName': customerName,
        if (orderNumber != null) 'orderNumber': orderNumber,
        if (subject != null) 'subject': subject,
        'issueDate': issueDate.toIso8601String(),
        'expiryDate': expiryDate.toIso8601String(),
        'templateFamily': templateFamily,
        'isTaxInclusive': isTaxInclusive,
        'subtotal': subtotal,
        'taxAmount': taxAmount,
        'totalAmount': totalAmount,
        if (customerNotes != null) 'customerNotes': customerNotes,
        if (terms != null) 'terms': terms,
        'status': status,
        if (convertedInvoiceId != null) 'convertedInvoiceId': convertedInvoiceId,
        'items': items.map((i) => i.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };
}

class PurchaseOrderItemModel {
  final String? productId;
  final String description;
  final String? specifications;
  final double quantity;
  final double receivedQty;
  final double unitCost;
  final double taxRate;
  final double taxAmount;
  final double totalAmount;

  PurchaseOrderItemModel({
    this.productId,
    required this.description,
    this.specifications,
    required this.quantity,
    this.receivedQty = 0.0,
    required this.unitCost,
    this.taxRate = 0.10,
    double? taxAmount,
    double? totalAmount,
  })  : taxAmount = taxAmount ?? (quantity * unitCost * taxRate),
        totalAmount = totalAmount ?? (quantity * unitCost * (1 + taxRate));

  factory PurchaseOrderItemModel.fromJson(Map<String, dynamic> json) => PurchaseOrderItemModel(
        productId: json['productId']?.toString(),
        description: json['description']?.toString() ?? '',
        specifications: json['specifications']?.toString(),
        quantity: _toDouble(json['quantity'], 1),
        receivedQty: _toDouble(json['receivedQty']),
        unitCost: _toDouble(json['unitCost']),
        taxRate: _toDouble(json['taxRate'], 0.10),
        taxAmount: json['taxAmount'] != null ? _toDouble(json['taxAmount']) : null,
        totalAmount: json['totalAmount'] != null ? _toDouble(json['totalAmount']) : null,
      );

  Map<String, dynamic> toJson() => {
        if (productId != null) 'productId': productId,
        'description': description,
        if (specifications != null && specifications!.isNotEmpty) 'specifications': specifications,
        'quantity': quantity,
        'receivedQty': receivedQty,
        'unitCost': unitCost,
        'taxRate': taxRate,
        'taxAmount': taxAmount,
        'totalAmount': totalAmount,
      };
}

class PurchaseOrderModel {
  final String id;
  final String poNumber;
  final String supplierId;
  final String supplierName;
  final String? expenseAccountId;
  final String? expenseAccountCode;
  final String? expenseAccountName;
  final DateTime orderDate;
  final DateTime? expectedDate;
  final double subtotal;
  final double taxAmount;
  final double totalAmount;
  final String? notes;
  final String? terms;
  final String status; // DRAFT, ISSUED, PARTIALLY_RECEIVED, RECEIVED, BILLED, CANCELLED
  final String? convertedBillId;
  final List<PurchaseOrderItemModel> items;
  final DateTime createdAt;

  PurchaseOrderModel({
    required this.id,
    required this.poNumber,
    required this.supplierId,
    required this.supplierName,
    this.expenseAccountId,
    this.expenseAccountCode,
    this.expenseAccountName,
    required this.orderDate,
    this.expectedDate,
    required this.subtotal,
    required this.taxAmount,
    required this.totalAmount,
    this.notes,
    this.terms,
    required this.status,
    this.convertedBillId,
    this.items = const [],
    DateTime? createdAt,
  }) : createdAt = createdAt ?? orderDate;

  bool get isBilled => status.toUpperCase() == 'BILLED' || (convertedBillId?.isNotEmpty ?? false);

  String get displayStatus => switch (status.toUpperCase()) {
        'ISSUED' => 'Issued',
        'PARTIALLY_RECEIVED' => 'Partial',
        'RECEIVED' => 'Received',
        'BILLED' => 'Billed',
        'CANCELLED' => 'Cancelled',
        _ => 'Draft',
      };

  factory PurchaseOrderModel.fromJson(Map<String, dynamic> json) {
    final sup = json['supplier'] is Map ? json['supplier'] as Map<String, dynamic> : null;
    final acc = json['expenseAccount'] is Map ? json['expenseAccount'] as Map<String, dynamic> : null;
    final itemsRaw = json['items'] is List
        ? (json['items'] as List).whereType<Map<String, dynamic>>().map(PurchaseOrderItemModel.fromJson).toList()
        : <PurchaseOrderItemModel>[];

    return PurchaseOrderModel(
      id: json['id']?.toString() ?? '',
      poNumber: json['poNumber']?.toString() ?? '',
      supplierId: json['supplierId']?.toString() ?? sup?['id']?.toString() ?? '',
      supplierName: sup?['name']?.toString() ?? json['supplierName']?.toString() ?? 'Supplier',
      expenseAccountId: json['expenseAccountId']?.toString() ?? acc?['id']?.toString(),
      expenseAccountCode: acc?['code']?.toString() ?? json['expenseAccountCode']?.toString(),
      expenseAccountName: acc?['name']?.toString() ?? json['expenseAccountName']?.toString(),
      orderDate: _toDate(json['orderDate']),
      expectedDate: json['expectedDate'] != null ? _toDate(json['expectedDate']) : null,
      subtotal: _toDouble(json['subtotal']),
      taxAmount: _toDouble(json['taxAmount']),
      totalAmount: _toDouble(json['totalAmount']),
      notes: json['notes']?.toString(),
      terms: json['terms']?.toString(),
      status: (json['status'] ?? 'DRAFT').toString().toUpperCase(),
      convertedBillId: json['convertedBillId']?.toString(),
      items: itemsRaw,
      createdAt: _toDate(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'poNumber': poNumber,
        'supplierId': supplierId,
        'supplierName': supplierName,
        if (expenseAccountId != null) 'expenseAccountId': expenseAccountId,
        if (expenseAccountCode != null) 'expenseAccountCode': expenseAccountCode,
        if (expenseAccountName != null) 'expenseAccountName': expenseAccountName,
        'orderDate': orderDate.toIso8601String(),
        if (expectedDate != null) 'expectedDate': expectedDate!.toIso8601String(),
        'subtotal': subtotal,
        'taxAmount': taxAmount,
        'totalAmount': totalAmount,
        if (notes != null) 'notes': notes,
        if (terms != null) 'terms': terms,
        'status': status,
        if (convertedBillId != null) 'convertedBillId': convertedBillId,
        'items': items.map((i) => i.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };
}

class ReceiptVoucherModel {
  final String id;
  final String voucherNumber;
  final String? customerId;
  final String customerName;
  final String? invoiceId;
  final String? invoiceNumber;
  final DateTime issueDate;
  final String paymentMethod; // CASH | BANK | SPLIT
  final double cashAmount;
  final double bankAmount;
  final double amount;
  final String? receivedFrom;
  final String? reference;
  final String? notes;
  final String status; // POSTED | VOID
  final String? journalEntryNumber;
  final DateTime createdAt;

  ReceiptVoucherModel({
    required this.id,
    required this.voucherNumber,
    this.customerId,
    required this.customerName,
    this.invoiceId,
    this.invoiceNumber,
    required this.issueDate,
    this.paymentMethod = 'BANK',
    this.cashAmount = 0.0,
    this.bankAmount = 0.0,
    required this.amount,
    this.receivedFrom,
    this.reference,
    this.notes,
    this.status = 'POSTED',
    this.journalEntryNumber,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? issueDate;

  bool get isVoid => status.toUpperCase() == 'VOID';
  String get displayStatus => isVoid ? 'Void' : 'Posted';

  factory ReceiptVoucherModel.fromJson(Map<String, dynamic> json) {
    final cust = json['customer'] is Map ? json['customer'] as Map<String, dynamic> : null;
    final inv = json['invoice'] is Map ? json['invoice'] as Map<String, dynamic> : null;
    final je = json['journalEntry'] is Map ? json['journalEntry'] as Map<String, dynamic> : null;
    return ReceiptVoucherModel(
      id: json['id']?.toString() ?? '',
      voucherNumber: json['voucherNumber']?.toString() ?? '',
      customerId: json['customerId']?.toString() ?? cust?['id']?.toString(),
      customerName: cust?['name']?.toString() ??
          json['receivedFrom']?.toString() ??
          json['customerName']?.toString() ??
          'Customer',
      invoiceId: json['invoiceId']?.toString() ?? inv?['id']?.toString(),
      invoiceNumber: inv?['invoiceNumber']?.toString() ?? json['invoiceNumber']?.toString(),
      issueDate: _toDate(json['issueDate']),
      paymentMethod: (json['paymentMethod'] ?? 'BANK').toString().toUpperCase(),
      cashAmount: _toDouble(json['cashAmount']),
      bankAmount: _toDouble(json['bankAmount']),
      amount: _toDouble(json['amount']),
      receivedFrom: json['receivedFrom']?.toString(),
      reference: json['reference']?.toString(),
      notes: json['notes']?.toString(),
      status: (json['status'] ?? 'POSTED').toString().toUpperCase(),
      journalEntryNumber: json['journalEntryNumber']?.toString() ?? je?['entryNumber']?.toString(),
      createdAt: _toDate(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'voucherNumber': voucherNumber,
        if (customerId != null) 'customerId': customerId,
        'customerName': customerName,
        if (invoiceId != null) 'invoiceId': invoiceId,
        if (invoiceNumber != null) 'invoiceNumber': invoiceNumber,
        'issueDate': issueDate.toIso8601String(),
        'paymentMethod': paymentMethod,
        'cashAmount': cashAmount,
        'bankAmount': bankAmount,
        'amount': amount,
        if (receivedFrom != null) 'receivedFrom': receivedFrom,
        if (reference != null) 'reference': reference,
        if (notes != null) 'notes': notes,
        'status': status,
        if (journalEntryNumber != null) 'journalEntryNumber': journalEntryNumber,
        'createdAt': createdAt.toIso8601String(),
      };
}

class PaymentVoucherModel {
  final String id;
  final String voucherNumber;
  final String? supplierId;
  final String supplierName;
  final String? billId;
  final String? billNumber;
  final String? expenseAccountId;
  final String? expenseAccountCode;
  final String? expenseAccountName;
  final DateTime issueDate;
  final String paymentMethod; // CASH | BANK | SPLIT
  final double cashAmount;
  final double bankAmount;
  final double amount;
  final String? paidTo;
  final String? reference;
  final String? notes;
  final String status; // POSTED | VOID
  final String? journalEntryNumber;
  final DateTime createdAt;

  PaymentVoucherModel({
    required this.id,
    required this.voucherNumber,
    this.supplierId,
    required this.supplierName,
    this.billId,
    this.billNumber,
    this.expenseAccountId,
    this.expenseAccountCode,
    this.expenseAccountName,
    required this.issueDate,
    this.paymentMethod = 'BANK',
    this.cashAmount = 0.0,
    this.bankAmount = 0.0,
    required this.amount,
    this.paidTo,
    this.reference,
    this.notes,
    this.status = 'POSTED',
    this.journalEntryNumber,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? issueDate;

  bool get isVoid => status.toUpperCase() == 'VOID';
  String get displayStatus => isVoid ? 'Void' : 'Posted';

  factory PaymentVoucherModel.fromJson(Map<String, dynamic> json) {
    final sup = json['supplier'] is Map ? json['supplier'] as Map<String, dynamic> : null;
    final bill = json['bill'] is Map ? json['bill'] as Map<String, dynamic> : null;
    final acc = json['expenseAccount'] is Map ? json['expenseAccount'] as Map<String, dynamic> : null;
    final je = json['journalEntry'] is Map ? json['journalEntry'] as Map<String, dynamic> : null;
    return PaymentVoucherModel(
      id: json['id']?.toString() ?? '',
      voucherNumber: json['voucherNumber']?.toString() ?? '',
      supplierId: json['supplierId']?.toString() ?? sup?['id']?.toString(),
      supplierName: sup?['name']?.toString() ??
          json['paidTo']?.toString() ??
          json['supplierName']?.toString() ??
          'Supplier',
      billId: json['billId']?.toString() ?? bill?['id']?.toString(),
      billNumber: bill?['billNumber']?.toString() ?? json['billNumber']?.toString(),
      expenseAccountId: json['expenseAccountId']?.toString() ?? acc?['id']?.toString(),
      expenseAccountCode: acc?['code']?.toString() ?? json['expenseAccountCode']?.toString(),
      expenseAccountName: acc?['name']?.toString() ?? json['expenseAccountName']?.toString(),
      issueDate: _toDate(json['issueDate']),
      paymentMethod: (json['paymentMethod'] ?? 'BANK').toString().toUpperCase(),
      cashAmount: _toDouble(json['cashAmount']),
      bankAmount: _toDouble(json['bankAmount']),
      amount: _toDouble(json['amount']),
      paidTo: json['paidTo']?.toString(),
      reference: json['reference']?.toString(),
      notes: json['notes']?.toString(),
      status: (json['status'] ?? 'POSTED').toString().toUpperCase(),
      journalEntryNumber: json['journalEntryNumber']?.toString() ?? je?['entryNumber']?.toString(),
      createdAt: _toDate(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'voucherNumber': voucherNumber,
        if (supplierId != null) 'supplierId': supplierId,
        'supplierName': supplierName,
        if (billId != null) 'billId': billId,
        if (billNumber != null) 'billNumber': billNumber,
        if (expenseAccountId != null) 'expenseAccountId': expenseAccountId,
        if (expenseAccountCode != null) 'expenseAccountCode': expenseAccountCode,
        if (expenseAccountName != null) 'expenseAccountName': expenseAccountName,
        'issueDate': issueDate.toIso8601String(),
        'paymentMethod': paymentMethod,
        'cashAmount': cashAmount,
        'bankAmount': bankAmount,
        'amount': amount,
        if (paidTo != null) 'paidTo': paidTo,
        if (reference != null) 'reference': reference,
        if (notes != null) 'notes': notes,
        'status': status,
        if (journalEntryNumber != null) 'journalEntryNumber': journalEntryNumber,
        'createdAt': createdAt.toIso8601String(),
      };
}

class DeliveryNoteItemModel {
  final String? productId;
  final String description;
  final String? specifications;
  final double orderedQty;
  final double dispatchedQty;

  DeliveryNoteItemModel({
    this.productId,
    required this.description,
    this.specifications,
    required this.orderedQty,
    required this.dispatchedQty,
  });

  factory DeliveryNoteItemModel.fromJson(Map<String, dynamic> json) => DeliveryNoteItemModel(
        productId: json['productId']?.toString(),
        description: json['description']?.toString() ?? '',
        specifications: json['specifications']?.toString(),
        orderedQty: _toDouble(json['orderedQty'], 1),
        dispatchedQty: _toDouble(json['dispatchedQty'], 1),
      );

  Map<String, dynamic> toJson() => {
        if (productId != null) 'productId': productId,
        'description': description,
        if (specifications != null && specifications!.isNotEmpty) 'specifications': specifications,
        'orderedQty': orderedQty,
        'dispatchedQty': dispatchedQty,
      };
}

class DeliveryNoteModel {
  final String id;
  final String dnNumber;
  final String? invoiceId;
  final String? invoiceNumber;
  final String? customerId;
  final String customerName;
  final DateTime deliveryDate;
  final String? shippingAddress;
  final String? driverName;
  final String? vehicleNumber;
  final String? receivedByName;
  final DateTime? deliveredAt;
  final String? notes;
  final String status; // PENDING | DISPATCHED | DELIVERED | CANCELLED
  final List<DeliveryNoteItemModel> items;
  final DateTime createdAt;

  DeliveryNoteModel({
    required this.id,
    required this.dnNumber,
    this.invoiceId,
    this.invoiceNumber,
    this.customerId,
    required this.customerName,
    required this.deliveryDate,
    this.shippingAddress,
    this.driverName,
    this.vehicleNumber,
    this.receivedByName,
    this.deliveredAt,
    this.notes,
    this.status = 'PENDING',
    this.items = const [],
    DateTime? createdAt,
  }) : createdAt = createdAt ?? deliveryDate;

  String get displayStatus => switch (status.toUpperCase()) {
        'DISPATCHED' => 'Dispatched',
        'DELIVERED' => 'Delivered',
        'CANCELLED' => 'Cancelled',
        _ => 'Pending',
      };

  factory DeliveryNoteModel.fromJson(Map<String, dynamic> json) {
    final cust = json['customer'] is Map ? json['customer'] as Map<String, dynamic> : null;
    final inv = json['invoice'] is Map ? json['invoice'] as Map<String, dynamic> : null;
    final itemsRaw = json['items'] is List
        ? (json['items'] as List).whereType<Map<String, dynamic>>().map(DeliveryNoteItemModel.fromJson).toList()
        : <DeliveryNoteItemModel>[];

    return DeliveryNoteModel(
      id: json['id']?.toString() ?? '',
      dnNumber: json['dnNumber']?.toString() ?? '',
      invoiceId: json['invoiceId']?.toString() ?? inv?['id']?.toString(),
      invoiceNumber: inv?['invoiceNumber']?.toString() ?? json['invoiceNumber']?.toString(),
      customerId: json['customerId']?.toString() ?? cust?['id']?.toString(),
      customerName: cust?['name']?.toString() ?? json['customerName']?.toString() ?? 'Walk-in Customer',
      deliveryDate: _toDate(json['deliveryDate']),
      shippingAddress: json['shippingAddress']?.toString() ?? cust?['address']?.toString(),
      driverName: json['driverName']?.toString(),
      vehicleNumber: json['vehicleNumber']?.toString(),
      receivedByName: json['receivedByName']?.toString(),
      deliveredAt: json['deliveredAt'] != null ? _toDate(json['deliveredAt']) : null,
      notes: json['notes']?.toString(),
      status: (json['status'] ?? 'PENDING').toString().toUpperCase(),
      items: itemsRaw,
      createdAt: _toDate(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'dnNumber': dnNumber,
        if (invoiceId != null) 'invoiceId': invoiceId,
        if (invoiceNumber != null) 'invoiceNumber': invoiceNumber,
        if (customerId != null) 'customerId': customerId,
        'customerName': customerName,
        'deliveryDate': deliveryDate.toIso8601String(),
        if (shippingAddress != null) 'shippingAddress': shippingAddress,
        if (driverName != null) 'driverName': driverName,
        if (vehicleNumber != null) 'vehicleNumber': vehicleNumber,
        if (receivedByName != null) 'receivedByName': receivedByName,
        if (deliveredAt != null) 'deliveredAt': deliveredAt!.toIso8601String(),
        if (notes != null) 'notes': notes,
        'status': status,
        'items': items.map((i) => i.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };
}

class BankReconciliationLineModel {
  final String id;
  final String? journalLineId;
  final String? matchedEntryNumber;
  final DateTime transactionDate;
  final String? reference;
  final String? description;
  final double amount;
  final bool isMatched;

  BankReconciliationLineModel({
    required this.id,
    this.journalLineId,
    this.matchedEntryNumber,
    required this.transactionDate,
    this.reference,
    this.description,
    required this.amount,
    this.isMatched = false,
  });

  factory BankReconciliationLineModel.fromJson(Map<String, dynamic> json) {
    final jl = json['journalLine'] is Map ? json['journalLine'] as Map<String, dynamic> : null;
    final je = jl?['journalEntry'] is Map ? jl!['journalEntry'] as Map<String, dynamic> : null;
    return BankReconciliationLineModel(
      id: json['id']?.toString() ?? '',
      journalLineId: json['journalLineId']?.toString(),
      matchedEntryNumber: je?['entryNumber']?.toString() ?? json['matchedEntryNumber']?.toString(),
      transactionDate: _toDate(json['transactionDate']),
      reference: json['reference']?.toString(),
      description: json['description']?.toString(),
      amount: _toDouble(json['amount']),
      isMatched: json['isMatched'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (journalLineId != null) 'journalLineId': journalLineId,
        if (matchedEntryNumber != null) 'matchedEntryNumber': matchedEntryNumber,
        'transactionDate': transactionDate.toIso8601String(),
        if (reference != null) 'reference': reference,
        if (description != null) 'description': description,
        'amount': amount,
        'isMatched': isMatched,
      };
}

class UnmatchedBookLineModel {
  final String id;
  final String journalEntryId;
  final String entryNumber;
  final DateTime transactionDate;
  final String description;
  final String? referenceType;
  final double debit;
  final double credit;
  final double signedAmount;

  UnmatchedBookLineModel({
    required this.id,
    required this.journalEntryId,
    required this.entryNumber,
    required this.transactionDate,
    required this.description,
    this.referenceType,
    required this.debit,
    required this.credit,
    required this.signedAmount,
  });

  factory UnmatchedBookLineModel.fromJson(Map<String, dynamic> json) {
    return UnmatchedBookLineModel(
      id: json['id']?.toString() ?? '',
      journalEntryId: json['journalEntryId']?.toString() ?? '',
      entryNumber: json['entryNumber']?.toString() ?? '',
      transactionDate: _toDate(json['transactionDate']),
      description: json['description']?.toString() ?? '',
      referenceType: json['referenceType']?.toString(),
      debit: _toDouble(json['debit']),
      credit: _toDouble(json['credit']),
      signedAmount: _toDouble(json['signedAmount']),
    );
  }
}

class BankReconciliationModel {
  final String id;
  final String reconciliationNumber;
  final String bankAccountId;
  final String bankAccountCode;
  final String bankAccountName;
  final DateTime statementDate;
  final double statementBalance;
  final double ledgerBalance;
  final double clearedBalance;
  final double difference;
  final String? notes;
  final String status; // IN_PROGRESS | COMPLETED
  final int totalLines;
  final int matchedLines;
  final int unmatchedLines;
  final List<BankReconciliationLineModel> lines;
  final DateTime createdAt;

  BankReconciliationModel({
    required this.id,
    required this.reconciliationNumber,
    required this.bankAccountId,
    this.bankAccountCode = '1020',
    this.bankAccountName = 'Bank',
    required this.statementDate,
    required this.statementBalance,
    required this.ledgerBalance,
    this.clearedBalance = 0.0,
    required this.difference,
    this.notes,
    this.status = 'IN_PROGRESS',
    this.totalLines = 0,
    this.matchedLines = 0,
    this.unmatchedLines = 0,
    this.lines = const [],
    DateTime? createdAt,
  }) : createdAt = createdAt ?? statementDate;

  bool get isCompleted => status.toUpperCase() == 'COMPLETED';
  String get displayStatus => isCompleted ? 'Completed' : 'In Progress';

  factory BankReconciliationModel.fromJson(Map<String, dynamic> json) {
    final bankAcc = json['bankAccount'] is Map ? json['bankAccount'] as Map<String, dynamic> : null;
    final parsedLines = json['lines'] is List &&
            (json['lines'] as List).isNotEmpty &&
            (json['lines'] as List).first is Map &&
            ((json['lines'] as List).first as Map).containsKey('amount')
        ? (json['lines'] as List).whereType<Map<String, dynamic>>().map(BankReconciliationLineModel.fromJson).toList()
        : <BankReconciliationLineModel>[];

    final totalCount = json['totalLines'] is num
        ? (json['totalLines'] as num).toInt()
        : (parsedLines.isNotEmpty ? parsedLines.length : (json['lines'] is List ? (json['lines'] as List).length : 0));
    final matchedCount = json['matchedLines'] is num
        ? (json['matchedLines'] as num).toInt()
        : (parsedLines.isNotEmpty
            ? parsedLines.where((l) => l.isMatched).length
            : (json['lines'] is List
                ? (json['lines'] as List).where((e) => e is Map && e['isMatched'] == true).length
                : 0));

    return BankReconciliationModel(
      id: json['id']?.toString() ?? '',
      reconciliationNumber: json['reconciliationNumber']?.toString() ?? '',
      bankAccountId: json['bankAccountId']?.toString() ?? bankAcc?['id']?.toString() ?? '',
      bankAccountCode: bankAcc?['code']?.toString() ?? json['bankAccountCode']?.toString() ?? '1020',
      bankAccountName: bankAcc?['name']?.toString() ?? json['bankAccountName']?.toString() ?? 'Bank',
      statementDate: _toDate(json['statementDate']),
      statementBalance: _toDouble(json['statementBalance']),
      ledgerBalance: _toDouble(json['ledgerBalance']),
      clearedBalance: _toDouble(json['clearedBalance']),
      difference: _toDouble(json['difference']),
      notes: json['notes']?.toString(),
      status: (json['status'] ?? 'IN_PROGRESS').toString().toUpperCase(),
      totalLines: totalCount,
      matchedLines: matchedCount,
      unmatchedLines: (totalCount - matchedCount).clamp(0, totalCount),
      lines: parsedLines,
      createdAt: _toDate(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'reconciliationNumber': reconciliationNumber,
        'bankAccountId': bankAccountId,
        'bankAccountCode': bankAccountCode,
        'bankAccountName': bankAccountName,
        'statementDate': statementDate.toIso8601String(),
        'statementBalance': statementBalance,
        'ledgerBalance': ledgerBalance,
        'clearedBalance': clearedBalance,
        'difference': difference,
        if (notes != null) 'notes': notes,
        'status': status,
        'totalLines': totalLines,
        'matchedLines': matchedLines,
        'unmatchedLines': unmatchedLines,
      'lines': lines.map((l) => l.toJson()).toList(),
      'createdAt': createdAt.toIso8601String(),
    };
}

class CategorizationRuleModel {
  final String id;
  final String keyword;
  final String accountCode;
  final String accountName;
  final String categoryName;
  final double vatRate;
  final DateTime createdAt;

  CategorizationRuleModel({
    required this.id,
    required this.keyword,
    required this.accountCode,
    required this.accountName,
    this.categoryName = 'Operating Expense',
    this.vatRate = 0.10,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  factory CategorizationRuleModel.fromJson(Map<String, dynamic> json) => CategorizationRuleModel(
        id: json['id']?.toString() ?? '',
        keyword: json['keyword']?.toString() ?? '',
        accountCode: json['accountCode']?.toString() ?? '6090',
        accountName: json['accountName']?.toString() ?? 'Other Expenses',
        categoryName: json['categoryName']?.toString() ?? 'Operating Expense',
        vatRate: _toDouble(json['vatRate'], 0.10),
        createdAt: _toDate(json['createdAt']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'keyword': keyword,
        'accountCode': accountCode,
        'accountName': accountName,
        'categoryName': categoryName,
        'vatRate': vatRate,
        'createdAt': createdAt.toIso8601String(),
      };
}

class ImportBatchModel {
  final String id;
  final String batchType;
  final String cutOffDate;
  final String summary;
  final String status; // COMMITTED | ROLLED_BACK
  final List<String> createdIds;
  final DateTime createdAt;

  ImportBatchModel({
    required this.id,
    required this.batchType,
    required this.cutOffDate,
    required this.summary,
    this.status = 'COMMITTED',
    this.createdIds = const [],
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  factory ImportBatchModel.fromJson(Map<String, dynamic> json) => ImportBatchModel(
        id: json['id']?.toString() ?? '',
        batchType: json['batchType']?.toString() ?? 'TRIAL_BALANCE',
        cutOffDate: json['cutOffDate']?.toString() ?? '',
        summary: json['summary']?.toString() ?? '',
        status: json['status']?.toString() ?? 'COMMITTED',
        createdIds: (json['createdIds'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        createdAt: _toDate(json['createdAt']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'batchType': batchType,
        'cutOffDate': cutOffDate,
        'summary': summary,
        'status': status,
        'createdIds': createdIds,
        'createdAt': createdAt.toIso8601String(),
      };
}

class PartyLedgerModel {
  final String id;
  final String partyId;
  final String ledgerType; // CUSTOMER | SUPPLIER
  final String controlAccountId;
  final String? groupId;
  final String code;
  final String name;
  final double balance;
  final bool isActive;

  PartyLedgerModel({
    required this.id,
    required this.partyId,
    required this.ledgerType,
    required this.controlAccountId,
    this.groupId,
    required this.code,
    required this.name,
    this.balance = 0.0,
    this.isActive = true,
  });

  factory PartyLedgerModel.fromJson(Map<String, dynamic> json) => PartyLedgerModel(
        id: json['id']?.toString() ?? '',
        partyId: json['partyId']?.toString() ?? '',
        ledgerType: (json['ledgerType'] ?? 'CUSTOMER').toString().toUpperCase(),
        controlAccountId: json['controlAccountId']?.toString() ?? '',
        groupId: json['groupId']?.toString(),
        code: json['code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        balance: _toDouble(json['balance']),
        isActive: json['isActive'] != false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'partyId': partyId,
        'ledgerType': ledgerType,
        'controlAccountId': controlAccountId,
        'groupId': groupId,
        'code': code,
        'name': name,
        'balance': balance,
        'isActive': isActive,
      };
}

class CustomerProfileModel {
  final double creditLimit;
  final String paymentTerms;
  final bool allowCredit;
  final bool allowTab;
  final bool isActive;

  CustomerProfileModel({
    this.creditLimit = 0.0,
    this.paymentTerms = 'Net 30',
    this.allowCredit = true,
    this.allowTab = false,
    this.isActive = true,
  });

  factory CustomerProfileModel.fromJson(Map<String, dynamic> json) => CustomerProfileModel(
        creditLimit: _toDouble(json['creditLimit']),
        paymentTerms: json['paymentTerms']?.toString() ?? 'Net 30',
        allowCredit: json['allowCredit'] != false,
        allowTab: json['allowTab'] == true,
        isActive: json['isActive'] != false,
      );

  Map<String, dynamic> toJson() => {
        'creditLimit': creditLimit,
        'paymentTerms': paymentTerms,
        'allowCredit': allowCredit,
        'allowTab': allowTab,
        'isActive': isActive,
      };
}

class SupplierProfileModel {
  final String paymentTerms;
  final bool isActive;

  SupplierProfileModel({
    this.paymentTerms = 'Net 30',
    this.isActive = true,
  });

  factory SupplierProfileModel.fromJson(Map<String, dynamic> json) => SupplierProfileModel(
        paymentTerms: json['paymentTerms']?.toString() ?? 'Net 30',
        isActive: json['isActive'] != false,
      );

  Map<String, dynamic> toJson() => {
        'paymentTerms': paymentTerms,
        'isActive': isActive,
      };
}

class PartyModel {
  final String id;
  final String companyId;
  final String name;
  final String partyType; // INDIVIDUAL | COMPANY
  final String? email;
  final String? phone;
  final String? crNumber;
  final String? vatNumber;
  final String? address;
  final String? notes;
  final bool isActive;
  final bool isCustomer;
  final bool isSupplier;
  final CustomerProfileModel? customerProfile;
  final SupplierProfileModel? supplierProfile;
  final String? customerId;
  final String? supplierId;
  final PartyLedgerModel? customerLedger;
  final PartyLedgerModel? supplierLedger;
  final double receivableBalance;
  final double payableBalance;
  final int openInvoiceCount;
  final double overdueReceivableAmount;
  final int openBillCount;
  final double overduePayableAmount;
  final DateTime createdAt;

  PartyModel({
    required this.id,
    this.companyId = '',
    required this.name,
    this.partyType = 'COMPANY',
    this.email,
    this.phone,
    this.crNumber,
    this.vatNumber,
    this.address,
    this.notes,
    this.isActive = true,
    this.isCustomer = false,
    this.isSupplier = false,
    this.customerProfile,
    this.supplierProfile,
    this.customerId,
    this.supplierId,
    this.customerLedger,
    this.supplierLedger,
    this.receivableBalance = 0.0,
    this.payableBalance = 0.0,
    this.openInvoiceCount = 0,
    this.overdueReceivableAmount = 0.0,
    this.openBillCount = 0,
    this.overduePayableAmount = 0.0,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  factory PartyModel.fromJson(Map<String, dynamic> json) => PartyModel(
        id: json['id']?.toString() ?? '',
        companyId: json['companyId']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        partyType: (json['partyType'] ?? 'COMPANY').toString().toUpperCase(),
        email: json['email']?.toString(),
        phone: json['phone']?.toString(),
        crNumber: json['crNumber']?.toString(),
        vatNumber: json['vatNumber']?.toString(),
        address: json['address']?.toString(),
        notes: json['notes']?.toString(),
        isActive: json['isActive'] != false,
        isCustomer: json['isCustomer'] == true || json['customerProfile'] != null,
        isSupplier: json['isSupplier'] == true || json['supplierProfile'] != null,
        customerProfile: json['customerProfile'] is Map<String, dynamic>
            ? CustomerProfileModel.fromJson(json['customerProfile'] as Map<String, dynamic>)
            : null,
        supplierProfile: json['supplierProfile'] is Map<String, dynamic>
            ? SupplierProfileModel.fromJson(json['supplierProfile'] as Map<String, dynamic>)
            : null,
        customerId: json['customerId']?.toString(),
        supplierId: json['supplierId']?.toString(),
        customerLedger: json['customerLedger'] is Map<String, dynamic>
            ? PartyLedgerModel.fromJson(json['customerLedger'] as Map<String, dynamic>)
            : null,
        supplierLedger: json['supplierLedger'] is Map<String, dynamic>
            ? PartyLedgerModel.fromJson(json['supplierLedger'] as Map<String, dynamic>)
            : null,
        receivableBalance: _toDouble(json['receivableBalance']),
        payableBalance: _toDouble(json['payableBalance']),
        openInvoiceCount: (json['openInvoiceCount'] as num?)?.toInt() ?? 0,
        overdueReceivableAmount: _toDouble(json['overdueReceivableAmount']),
        openBillCount: (json['openBillCount'] as num?)?.toInt() ?? 0,
        overduePayableAmount: _toDouble(json['overduePayableAmount']),
        createdAt: _toDate(json['createdAt']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'companyId': companyId,
        'name': name,
        'partyType': partyType,
        'email': email,
        'phone': phone,
        'crNumber': crNumber,
        'vatNumber': vatNumber,
        'address': address,
        'notes': notes,
        'isActive': isActive,
        'isCustomer': isCustomer,
        'isSupplier': isSupplier,
        if (customerProfile != null) 'customerProfile': customerProfile!.toJson(),
        if (supplierProfile != null) 'supplierProfile': supplierProfile!.toJson(),
        'customerId': customerId,
        'supplierId': supplierId,
        if (customerLedger != null) 'customerLedger': customerLedger!.toJson(),
        if (supplierLedger != null) 'supplierLedger': supplierLedger!.toJson(),
        'receivableBalance': receivableBalance,
        'payableBalance': payableBalance,
        'openInvoiceCount': openInvoiceCount,
        'overdueReceivableAmount': overdueReceivableAmount,
        'openBillCount': openBillCount,
        'overduePayableAmount': overduePayableAmount,
        'createdAt': createdAt.toIso8601String(),
      };
}

class PartyDuplicateMatchModel {
  final String id;
  final String name;
  final String partyType;
  final String? phone;
  final String? email;
  final String? crNumber;
  final String? vatNumber;
  final String? address;
  final bool isCustomer;
  final bool isSupplier;
  final List<String> matchReasons;
  final int score;

  PartyDuplicateMatchModel({
    required this.id,
    required this.name,
    required this.partyType,
    this.phone,
    this.email,
    this.crNumber,
    this.vatNumber,
    this.address,
    this.isCustomer = false,
    this.isSupplier = false,
    this.matchReasons = const [],
    this.score = 0,
  });

  factory PartyDuplicateMatchModel.fromJson(Map<String, dynamic> json) => PartyDuplicateMatchModel(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        partyType: (json['partyType'] ?? 'COMPANY').toString(),
        phone: json['phone']?.toString(),
        email: json['email']?.toString(),
        crNumber: json['crNumber']?.toString(),
        vatNumber: json['vatNumber']?.toString(),
        address: json['address']?.toString(),
        isCustomer: json['isCustomer'] == true,
        isSupplier: json['isSupplier'] == true,
        matchReasons: (json['matchReasons'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        score: (json['score'] as num?)?.toInt() ?? 0,
      );
}

class AccountGroupNodeModel {
  final String id;
  final String name;
  final String? code;
  final String rootType;
  final String normalBalance;
  final String reportType;
  final String? parentGroupId;
  final int sortOrder;
  final bool isSystem;
  final bool isActive;
  final double balance;
  final List<AccountGroupNodeModel> children;
  final List<AccountModel> accounts;
  final List<PartyLedgerModel> partyLedgers;

  AccountGroupNodeModel({
    required this.id,
    required this.name,
    this.code,
    required this.rootType,
    required this.normalBalance,
    required this.reportType,
    this.parentGroupId,
    this.sortOrder = 100,
    this.isSystem = false,
    this.isActive = true,
    this.balance = 0.0,
    this.children = const [],
    this.accounts = const [],
    this.partyLedgers = const [],
  });

  factory AccountGroupNodeModel.fromJson(Map<String, dynamic> json) => AccountGroupNodeModel(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        code: json['code']?.toString(),
        rootType: json['rootType']?.toString() ?? 'ASSET',
        normalBalance: json['normalBalance']?.toString() ?? 'DEBIT',
        reportType: json['reportType']?.toString() ?? 'BALANCE_SHEET',
        parentGroupId: json['parentGroupId']?.toString(),
        sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 100,
        isSystem: json['isSystem'] == true,
        isActive: json['isActive'] != false,
        balance: _toDouble(json['balance']),
        children: (json['children'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .map(AccountGroupNodeModel.fromJson)
                .toList() ??
            const [],
        accounts: (json['accounts'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .map(AccountModel.fromJson)
                .toList() ??
            const [],
        partyLedgers: (json['partyLedgers'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .map(PartyLedgerModel.fromJson)
                .toList() ??
            const [],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'code': code,
        'rootType': rootType,
        'normalBalance': normalBalance,
        'reportType': reportType,
        'parentGroupId': parentGroupId,
        'sortOrder': sortOrder,
        'isSystem': isSystem,
        'isActive': isActive,
        'balance': balance,
        'children': children.map((c) => c.toJson()).toList(),
        'accounts': accounts.map((a) => {
              'id': a.id,
              'code': a.code,
              'name': a.name,
              'category': a.category.toUpperCase(),
              'normalBalance': a.normalBalance.toUpperCase(),
              'balance': a.currentBalance,
              'isActive': a.isActive,
              'isSystem': a.isSystem,
              'groupId': a.groupId,
            }).toList(),
        'partyLedgers': partyLedgers.map((l) => l.toJson()).toList(),
      };
}

class AccountHierarchyTreeModel {
  final List<AccountGroupNodeModel> groups;
  final Map<String, dynamic> reconciliation;

  AccountHierarchyTreeModel({
    this.groups = const [],
    this.reconciliation = const {},
  });

  factory AccountHierarchyTreeModel.fromJson(Map<String, dynamic> json) => AccountHierarchyTreeModel(
        groups: (json['groups'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .map(AccountGroupNodeModel.fromJson)
                .toList() ??
            const [],
        reconciliation: json['reconciliation'] is Map<String, dynamic>
            ? json['reconciliation'] as Map<String, dynamic>
            : const {},
      );

  Map<String, dynamic> toJson() => {
        'groups': groups.map((g) => g.toJson()).toList(),
        'reconciliation': reconciliation,
      };
}

class AgingBucketsModel {
  final double current;
  final double days1To30;
  final double days31To60;
  final double days61To90;
  final double days91Plus;

  const AgingBucketsModel({
    this.current = 0.0,
    this.days1To30 = 0.0,
    this.days31To60 = 0.0,
    this.days61To90 = 0.0,
    this.days91Plus = 0.0,
  });

  factory AgingBucketsModel.fromJson(Map<String, dynamic> json) => AgingBucketsModel(
        current: _toDouble(json['current']),
        days1To30: _toDouble(json['days1To30']),
        days31To60: _toDouble(json['days31To60']),
        days61To90: _toDouble(json['days61To90']),
        days91Plus: _toDouble(json['days91Plus']),
      );
}

class AgingDocumentModel {
  final String id;
  final String documentType; // INVOICE | PURCHASE_BILL
  final String documentNumber;
  final DateTime issueDate;
  final DateTime? dueDate;
  final String? paymentTerms;
  final bool missingDueDate;
  final double totalAmount;
  final double settledAsOf;
  final double outstandingAmount;
  final int daysPastDue;
  final String bucket;
  final String status;

  AgingDocumentModel({
    required this.id,
    required this.documentType,
    required this.documentNumber,
    required this.issueDate,
    this.dueDate,
    this.paymentTerms,
    this.missingDueDate = false,
    this.totalAmount = 0.0,
    this.settledAsOf = 0.0,
    this.outstandingAmount = 0.0,
    this.daysPastDue = 0,
    this.bucket = 'current',
    this.status = 'ISSUED',
  });

  factory AgingDocumentModel.fromJson(Map<String, dynamic> json) => AgingDocumentModel(
        id: json['id']?.toString() ?? '',
        documentType: json['documentType']?.toString() ?? 'INVOICE',
        documentNumber: json['documentNumber']?.toString() ?? '',
        issueDate: _toDate(json['issueDate'] ?? json['billDate']),
        dueDate: json['dueDate'] != null ? _toDate(json['dueDate']) : null,
        paymentTerms: json['paymentTerms']?.toString(),
        missingDueDate: json['missingDueDate'] == true,
        totalAmount: _toDouble(json['totalAmount']),
        settledAsOf: _toDouble(json['settledAsOf']),
        outstandingAmount: _toDouble(json['outstandingAmount']),
        daysPastDue: (json['daysPastDue'] as num?)?.toInt() ?? 0,
        bucket: json['bucket']?.toString() ?? 'current',
        status: json['status']?.toString() ?? '',
      );
}

class AgingPartyRowModel {
  final String partyId;
  final String partyName;
  final String partyType;
  final String? ledgerCode;
  final AgingBucketsModel buckets;
  final double totalOutstanding;
  final double unappliedAmount;
  final double netPosition;
  final double ledgerBalance;
  final int missingDueDateCount;
  final List<AgingDocumentModel> documents;
  final List<Map<String, dynamic>> unappliedItems;

  AgingPartyRowModel({
    required this.partyId,
    required this.partyName,
    required this.partyType,
    this.ledgerCode,
    required this.buckets,
    this.totalOutstanding = 0.0,
    this.unappliedAmount = 0.0,
    this.netPosition = 0.0,
    this.ledgerBalance = 0.0,
    this.missingDueDateCount = 0,
    this.documents = const [],
    this.unappliedItems = const [],
  });

  factory AgingPartyRowModel.fromJson(Map<String, dynamic> json) => AgingPartyRowModel(
        partyId: json['partyId']?.toString() ?? '',
        partyName: json['partyName']?.toString() ?? '',
        partyType: json['partyType']?.toString() ?? 'COMPANY',
        ledgerCode: json['ledgerCode']?.toString(),
        buckets: AgingBucketsModel.fromJson(
          json['buckets'] is Map<String, dynamic> ? json['buckets'] as Map<String, dynamic> : const {},
        ),
        totalOutstanding: _toDouble(json['totalOutstanding']),
        unappliedAmount: _toDouble(json['unappliedCredits'] ?? json['unappliedAdvances']),
        netPosition: _toDouble(json['netReceivablePosition'] ?? json['netPayablePosition']),
        ledgerBalance: _toDouble(json['ledgerBalance']),
        missingDueDateCount: (json['missingDueDateCount'] as num?)?.toInt() ?? 0,
        documents: (json['documents'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .map(AgingDocumentModel.fromJson)
                .toList() ??
            const [],
        unappliedItems: (json['unappliedItems'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .toList() ??
            const [],
      );
}

class AgingReportModel {
  final String reportType;
  final String asOfDate;
  final AgingBucketsModel summaryBuckets;
  final double totalOutstanding;
  final double totalUnapplied;
  final double netPosition;
  final int missingDueDateCount;
  final String glControlCode;
  final double glControlBalance;
  final double subledgerBalance;
  final double agingNetBalance;
  final double glVsSubledgerDifference;
  final double glVsAgingDifference;
  final List<AgingPartyRowModel> parties;

  AgingReportModel({
    required this.reportType,
    required this.asOfDate,
    required this.summaryBuckets,
    this.totalOutstanding = 0.0,
    this.totalUnapplied = 0.0,
    this.netPosition = 0.0,
    this.missingDueDateCount = 0,
    this.glControlCode = '1200',
    this.glControlBalance = 0.0,
    this.subledgerBalance = 0.0,
    this.agingNetBalance = 0.0,
    this.glVsSubledgerDifference = 0.0,
    this.glVsAgingDifference = 0.0,
    this.parties = const [],
  });

  factory AgingReportModel.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'] is Map<String, dynamic>
        ? json['summary'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final rec = json['reconciliation'] is Map<String, dynamic>
        ? json['reconciliation'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return AgingReportModel(
      reportType: json['reportType']?.toString() ?? 'RECEIVABLES_AGING',
      asOfDate: json['asOfDate']?.toString() ?? '',
      summaryBuckets: AgingBucketsModel.fromJson(
        summary['buckets'] is Map<String, dynamic> ? summary['buckets'] as Map<String, dynamic> : const {},
      ),
      totalOutstanding: _toDouble(summary['totalOutstanding']),
      totalUnapplied: _toDouble(summary['totalUnappliedCredits'] ?? summary['totalUnappliedAdvances']),
      netPosition: _toDouble(summary['netReceivablePosition'] ?? summary['netPayablePosition']),
      missingDueDateCount: (summary['missingDueDateCount'] as num?)?.toInt() ?? 0,
      glControlCode: rec['glControlCode']?.toString() ?? '1200',
      glControlBalance: _toDouble(rec['glControlBalance']),
      subledgerBalance: _toDouble(rec['subledgerBalance']),
      agingNetBalance: _toDouble(rec['agingNetBalance']),
      glVsSubledgerDifference: _toDouble(rec['glVsSubledgerDifference']),
      glVsAgingDifference: _toDouble(rec['glVsAgingDifference']),
      parties: (json['parties'] as List?)
              ?.whereType<Map<String, dynamic>>()
              .map(AgingPartyRowModel.fromJson)
              .toList() ??
          const [],
    );
  }
}
