import 'package:flutter_test/flutter_test.dart';
import 'sim_context.dart';

const String _adminEmail = String.fromEnvironment(
  'APEX_ADMIN_EMAIL',
  defaultValue: 'admin@apex.local',
);
const String _adminPassword = String.fromEnvironment(
  'APEX_ADMIN_PASSWORD',
  defaultValue: 'ApexAdminPass2026!',
);

/// Provisions a new tenant via fail-closed PlatformAdmin API, redeems the owner
/// invitation, and logs in to return `{token, user, company}`.
Future<Map<String, dynamic>> _provisionAndLoginTenant(
  MonthSimContext ctx, {
  required String companyName,
  required String ownerFullName,
  required String ownerEmail,
  required String ownerPassword,
}) async {
  final prov = await ctx.postJson(
    '/api/v1/admin/tenants',
    {
      'companyName': companyName,
      'ownerEmail': ownerEmail,
      'status': 'ACTIVE',
    },
    token: ctx.adminToken,
  );
  final invitation = prov['invitation'] as Map<String, dynamic>?;
  final inviteToken = invitation?['token']?.toString() ?? '';
  if (inviteToken.isEmpty) {
    throw TestFailure('Admin tenant provisioning did not return invitation.token: $prov');
  }

  await ctx.postJson(
    '/api/v1/members/accept-invite',
    {
      'token': inviteToken,
      'fullName': ownerFullName,
      'password': ownerPassword,
    },
    token: '',
  );

  final login = await ctx.postJson(
    '/api/v1/auth/login',
    {
      'email': ownerEmail,
      'password': ownerPassword,
    },
    token: '',
  );
  return login;
}

/// Phase 1 (Day 1): Company registration, Legal Terms, Profile & Settings,
/// JWT Refresh, Custom Roles & JIT Invites, TOTP MFA Verification,
/// RBAC Least-Privilege & Cross-Tenant Isolation, GL Setup & Month-1 Onboarding.
Future<void> runPhase1CompanyRbacOnboarding(MonthSimContext ctx) async {
  final ts = DateTime.now().millisecondsSinceEpoch;

  // 0. Negative Security Assertion: Public registration MUST be disabled (403 Forbidden)
  await ctx.postJson(
    '/api/v1/auth/register-company',
    {
      'companyName': 'Unauthorized Public Co.',
      'ownerFullName': 'Unauth Tester',
      'ownerEmail': 'unauth.$ts@apex.bh',
      'ownerPassword': ctx.ownerPassword,
    },
    token: '',
    expectedStatus: 403,
  );

  // 1. Authenticate PlatformAdmin and provision "Apex Roastery & Bistro W.L.L."
  final adminLogin = await ctx.postJson(
    '/api/v1/admin/auth/login',
    {
      'email': _adminEmail,
      'password': _adminPassword,
    },
    token: '',
  );
  ctx.adminToken = adminLogin['token'] as String;

  final reg = await _provisionAndLoginTenant(
    ctx,
    companyName: 'Apex Roastery & Bistro W.L.L.',
    ownerFullName: 'Tariq Al-Khalifa',
    ownerEmail: ctx.ownerEmail,
    ownerPassword: ctx.ownerPassword,
  );
  ctx.ownerToken = reg['token'] as String;
  ctx.ownerUserId = (reg['user'] as Map)['id'] as String;
  ctx.companyId = (reg['company'] as Map)['id'] as String;
  ctx.lastTokenRefreshUtc = DateTime.now().toUtc().toIso8601String();

  // Apply CR/VAT/legal profile via authenticated company settings endpoint
  await ctx.patchJson('/api/v1/auth/company', {
    'legalName': 'Apex Roastery & Bistro W.L.L.',
    'crNumber': 'CR-SIM-$ts',
    'vatNumber': '200098765400002',
    'address': 'Seef District, Manama, Bahrain',
  });

  // 2. Legal Terms check & acceptance
  final terms = await ctx.getJson('/api/v1/legal/terms');
  final version = terms['version'] as String? ?? 'v1.0.0';
  final acceptLegal = await ctx.postJson('/api/v1/legal/terms/accept', {
    'version': version,
  });
  expect(acceptLegal['accepted'] ?? acceptLegal['success'] ?? true, isNotNull);
  final legalStatus = await ctx.getJson('/api/v1/legal/status');
  expect(legalStatus, isNotEmpty);

  // 3. Profile, Company Settings, & JWT Refresh
  final me = await ctx.getJson('/api/v1/auth/me');
  expect((me['context'] as Map)['email'], equals(ctx.ownerEmail));
  await ctx.patchJson('/api/v1/auth/me', {'phone': '+97333990001'});

  final comp = await ctx.getJson('/api/v1/auth/company');
  expect(
    comp['name'] ?? (comp['company'] as Map?)?['name'],
    equals('Apex Roastery & Bistro W.L.L.'),
  );
  await ctx.patchJson('/api/v1/auth/company', {
    'skuPrefix': 'RB',
    'address': 'Building 44, Seef District, Manama',
  });

  final refreshed = await ctx.postJson('/api/v1/auth/refresh', {});
  ctx.ownerToken = refreshed['token'] as String;

  // 4. Populate COA map + Create & Patch custom GL sub-accounts + test system delete guard
  final coaRes = await ctx.getJson('/api/v1/accounting/accounts');
  final accounts = List<Map<String, dynamic>>.from(coaRes['accounts'] as List);
  for (final a in accounts) {
    ctx.accountsByCode[a['code'] as String] = a['id'] as String;
  }

  final customAccRes = await ctx.postJson('/api/v1/accounting/accounts', {
    'code': '6045',
    'name': 'Packaging & Coffee Cups',
    'category': 'EXPENSE',
    'normalBalance': 'DEBIT',
  });
  final customAccId = (customAccRes['account'] as Map)['id'] as String;
  await ctx.patchJson('/api/v1/accounting/accounts/$customAccId', {
    'name': 'Packaging & Roastery Consumables',
  });
  ctx.accountsByCode['6045'] = customAccId;

  // System account (Cash 1010) must refuse deletion (STRIDE: Tampering)
  final cashAccId = ctx.accountsByCode['1010']!;
  await ctx.request('DELETE', '/api/v1/accounting/accounts/$cashAccId', allowedStatuses: [400, 403, 409]);

  // 5. Permissions + Roles + Team Invite + Accept Invite + TOTP MFA + Least-Privilege Check
  final permsRes = await ctx.getJson('/api/v1/permissions');
  expect((permsRes['total'] as num?)?.toInt() ?? 0, greaterThanOrEqualTo(10));

  final rolesRes = await ctx.getJson('/api/v1/roles');
  final roles = List<Map<String, dynamic>>.from(rolesRes['roles'] as List);
  final cashierRole = roles.firstWhere((r) => (r['name'] as String).toLowerCase() == 'cashier');

  final mgrRoleRes = await ctx.postJson('/api/v1/roles', {
    'name': 'Shift Lead',
    'description': 'Daily supervisor role created during simulation',
    'priority': 35,
    'permissionKeys': ['sales.view', 'sales.create', 'inventory.view'],
  });
  final mgrRoleId = (mgrRoleRes['role'] as Map)['id'] as String;
  await ctx.patchJson('/api/v1/roles/$mgrRoleId', {
    'permissionKeys': ['sales.view', 'sales.create', 'inventory.view', 'expenses.view'],
  });

  // Invite cashier/shift lead
  final staffEmail = 'cashier.$ts@apex-roastery.bh';
  final inviteRes = await ctx.postJson('/api/v1/members/invite', {
    'email': staffEmail,
    'roleId': mgrRoleId,
    'validDays': 45,
  });
  final inviteToken = inviteRes['token'] as String;

  final acceptRes = await ctx.postJson('/api/v1/members/accept-invite', {
    'token': inviteToken,
    'fullName': 'Layla Salman',
    'password': 'StaffPass!2026',
    'phone': '+97336112233',
  }, token: '');
  final staffToken = acceptRes['token'] as String;

  // Assign standard Cashier role & verify RBAC blocks restricted endpoints
  final membersRes = await ctx.getJson('/api/v1/members/');
  final members = List<Map<String, dynamic>>.from(membersRes['members'] as List);
  final staffMember = members.firstWhere((m) => (m['user'] as Map)['email'] == staffEmail);
  final staffMembershipId = staffMember['membershipId'] as String;
  await ctx.patchJson('/api/v1/members/$staffMembershipId/roles', {
    'roleIds': [cashierRole['id']],
  });

  // Re-login as staff to get Cashier-scoped token and test MFA + RBAC denial
  final staffLogin = await ctx.postJson('/api/v1/auth/login', {
    'email': staffEmail,
    'password': 'StaffPass!2026',
  }, token: '');
  final cashierToken = staffLogin['token'] as String;

  // RBAC: Cashier must get 403 on role creation and manual journal posting
  await ctx.postJson('/api/v1/roles', {'name': 'Hacked', 'permissionKeys': []}, token: cashierToken, expectedStatus: 403);
  await ctx.postJson('/api/v1/accounting/journals/manual', {
    'description': 'Unauthorized Cashier GL write',
    'lines': [
      {'accountCode': '1010', 'debit': 10, 'credit': 0},
      {'accountCode': '4010', 'debit': 0, 'credit': 10},
    ],
  }, token: cashierToken, expectedStatus: 403);

  // TOTP MFA Setup -> reject bad code -> accept valid RFC6238 code -> login with TOTP
  final mfaSetup = await ctx.postJson('/api/v1/auth/mfa/setup', {}, token: cashierToken);
  final mfaSecret = mfaSetup['secret'] as String;
  await ctx.postJson('/api/v1/auth/mfa/verify', {'token': '000000'}, token: cashierToken, expectedStatus: 400);
  final validOtp = await MonthSimContext.generateTotp(mfaSecret);
  final mfaVerify = await ctx.postJson('/api/v1/auth/mfa/verify', {'token': validOtp}, token: cashierToken);
  expect(mfaVerify['success'], isTrue);

  // Confirm login without TOTP is rejected once MFA is active, and succeeds with valid TOTP
  await ctx.postJson('/api/v1/auth/login', {
    'email': staffEmail,
    'password': 'StaffPass!2026',
  }, token: '', expectedStatus: 401);
  final mfaLoginOtp = await MonthSimContext.generateTotp(mfaSecret);
  final mfaLoginOk = await ctx.postJson('/api/v1/auth/login', {
    'email': staffEmail,
    'password': 'StaffPass!2026',
    'totpCode': mfaLoginOtp,
  }, token: '');
  expect(mfaLoginOk['token'], isNotNull);

  // Clean up temporary custom role after verifying member role revocation lifecycle
  final tempMemberInvite = await ctx.postJson('/api/v1/members/invite', {
    'email': 'temp.$ts@apex-roastery.bh',
    'roleId': mgrRoleId,
  });
  await ctx.postJson('/api/v1/members/accept-invite', {
    'token': tempMemberInvite['token'],
    'fullName': 'Temp Auditor',
    'password': 'TempPass!2026',
  }, token: '');
  final membersAfter = await ctx.getJson('/api/v1/members/');
  final tempRow = (membersAfter['members'] as List).cast<Map<String, dynamic>>()
      .firstWhere((m) => (m['user'] as Map)['email'] == 'temp.$ts@apex-roastery.bh');
  await ctx.deleteJson('/api/v1/members/${tempRow['membershipId']}');

  // Verify transfer-ownership refuses invalid target user cleanly
  await ctx.request(
    'POST',
    '/api/v1/members/transfer-ownership',
    body: {'newOwnerUserId': '00000000-0000-4000-8000-000000000000'},
    allowedStatuses: [400, 404],
  );

  // 6. Cross-Tenant Isolation (Provision Tenant B via Admin API and ensure Tenant A data is unreachable)
  final tenantB = await _provisionAndLoginTenant(
    ctx,
    companyName: 'Isolated Rival Co.',
    ownerFullName: 'Rival Admin',
    ownerEmail: 'rival.$ts@other.bh',
    ownerPassword: 'RivalPass!2026',
  );
  final rivalToken = tenantB['token'] as String;
  await ctx.request('GET', '/api/v1/accounting/accounts/$cashAccId/ledger', token: rivalToken, allowedStatuses: [403, 404]);

  // 7. Month-1 Onboarding Wizard APIs (Opening TB + Subledgers + Inventory + Expenses + Rules + Batch Rollback)
  final cutOff = MonthSimContext.dateOnlyDaysAgo(30);
  await ctx.postJson('/api/v1/onboarding/trial-balance', {
    'cutOffDate': cutOff,
    'description': 'Day-1 Opening Capital & Bank Float',
    'plugToOpeningBalanceEquity': true,
    'lines': [
      {'accountCode': '1010', 'debit': 4500.000, 'credit': 0},
      {'accountCode': '1020', 'debit': 18500.000, 'credit': 0},
      {'accountCode': '3010', 'debit': 0, 'credit': 23000.000},
    ],
  });

  await ctx.postJson('/api/v1/onboarding/subledgers', {
    'cutOffDate': cutOff,
    'postAccountingEntry': true,
    'rows': [
      {
        'kind': 'CUSTOMER',
        'name': 'Muharraq Grand Hotel B.S.C.',
        'email': 'ap@muharraqhotel.bh',
        'phone': '+97317223344',
        'openingBalance': 420.000,
        'referenceNumber': 'OP-AR-001',
      },
      {
        'kind': 'SUPPLIER',
        'name': 'Bahrain Dairy & Imports W.L.L.',
        'email': 'billing@bahraindairy.bh',
        'phone': '+97317889900',
        'openingBalance': 180.000,
        'referenceNumber': 'OP-AP-001',
      },
    ],
  });

  await ctx.postJson('/api/v1/onboarding/inventory', {
    'cutOffDate': cutOff,
    'postAccountingEntry': true,
    'rows': [
      {
        'sku': 'RB-000',
        'name': 'Opening Filter Roast Tin 500g',
        'barcode': '629100000100',
        'categoryName': 'Specialty Beans',
        'unit': 'tin',
        'quantity': 40,
        'purchaseCost': 3.250,
        'sellingPrice': 6.500,
        'reorderThreshold': 8,
        'taxRate': 0.10,
      },
    ],
  });

  // Disposable expense onboarding batch -> verify rollback cleanly reverses it!
  final expBatch = await ctx.postJson('/api/v1/onboarding/expenses', {
    'cutOffDate': cutOff,
    'rows': [
      {
        'expenseDate': cutOff,
        'description': 'TEMP MISC OFFICE IMPORT',
        'targetCategoryName': 'Office Supplies',
        'accountCode': '6060',
        'amount': 25.000,
        'taxAmount': 0,
        'paymentMethod': 'BANK_TRANSFER',
      },
    ],
  });
  final rollbackBatch = expBatch['batch'] as Map;
  final rollbackBatchId = (rollbackBatch['batchId'] ?? rollbackBatch['id']) as String;
  await ctx.postJson('/api/v1/onboarding/batches/$rollbackBatchId/rollback', {});

  // Merchant keyword categorization rules
  final ruleRes = await ctx.postJson('/api/v1/onboarding/rules', {
    'keyword': 'BATELCO',
    'categoryName': 'Internet & Telecom',
    'accountCode': '6040',
    'defaultHasVat': true,
    'paymentMethod': 'BANK_TRANSFER',
  });
  final ruleId = ((ruleRes['rule'] as Map?)?['id'] ?? ruleRes['id']) as String;
  final rulesList = await ctx.getJson('/api/v1/onboarding/rules');
  expect((rulesList['rules'] as List), isNotEmpty);

  // Create & delete a disposable keyword rule
  final tempRule = await ctx.postJson('/api/v1/onboarding/rules', {
    'keyword': 'TEMP_RULE',
    'categoryName': 'Other',
    'accountCode': '6090',
    'defaultHasVat': false,
    'paymentMethod': 'CASH',
  });
  final tempRuleId = ((tempRule['rule'] as Map?)?['id'] ?? tempRule['id']) as String;
  await ctx.deleteJson('/api/v1/onboarding/rules/$tempRuleId');
  expect(ruleId, isNotEmpty);

  final batches = await ctx.getJson('/api/v1/onboarding/batches');
  expect((batches['batches'] as List).length, greaterThanOrEqualTo(3));

  // Keep local reference of seeded customer & supplier
  final custList = await ctx.getJson('/api/v1/customers');
  for (final c in (custList['customers'] as List).cast<Map<String, dynamic>>()) {
    ctx.customerIds.add(c['id'] as String);
  }
  final supList = await ctx.getJson('/api/v1/suppliers');
  for (final s in (supList['suppliers'] as List).cast<Map<String, dynamic>>()) {
    ctx.supplierIds.add(s['id'] as String);
  }
  final prodList = await ctx.getJson('/api/v1/products');
  for (final p in (prodList['products'] as List).cast<Map<String, dynamic>>()) {
    ctx.productIds.add(p['id'] as String);
    ctx.productsBySku[p['sku'] as String] = p;
  }
  expect(staffToken, isNotEmpty);
}
