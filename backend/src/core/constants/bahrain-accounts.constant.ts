import { AccountCategory, NormalBalance } from '@prisma/client';

export const SYSTEM_PERMISSIONS = [
  // Company Management
  { key: 'company.view', category: 'Company', label: 'View Company Details', description: 'Can view company profile and settings' },
  { key: 'company.edit', category: 'Company', label: 'Edit Company Details', description: 'Can edit company legal information and tax settings' },
  { key: 'company.settings', category: 'Company', label: 'Manage Settings', description: 'Can update general business parameters' },
  { key: 'company.members', category: 'Company', label: 'Manage Employees', description: 'Can invite, edit, or remove staff members' },
  { key: 'company.roles', category: 'Company', label: 'Manage Roles', description: 'Can create and configure custom roles and permissions' },

  // Sales & POS
  { key: 'sales.view', category: 'Sales', label: 'View Sales History', description: 'Can review past transactions and receipts' },
  { key: 'sales.create', category: 'Sales', label: 'Process Sales', description: 'Can operate POS terminal and checkout customers' },
  { key: 'sales.cancel', category: 'Sales', label: 'Void Sales', description: 'Can void incomplete or erroneous sales' },
  { key: 'sales.refund', category: 'Sales', label: 'Issue Refunds', description: 'Can process customer returns and refund payments' },
  { key: 'sales.discount', category: 'Sales', label: 'Apply Discounts', description: 'Can apply percentage or fixed discounts' },
  { key: 'sales.price_override', category: 'Sales', label: 'Price Override', description: 'Can alter unit price at checkout' },

  // Inventory
  { key: 'inventory.view', category: 'Inventory', label: 'View Stock', description: 'Can inspect product quantities and costs' },
  { key: 'inventory.create', category: 'Inventory', label: 'Add Products', description: 'Can register new items and barcodes' },
  { key: 'inventory.edit', category: 'Inventory', label: 'Edit Products', description: 'Can modify prices, SKUs, and categories' },
  { key: 'inventory.adjust', category: 'Inventory', label: 'Adjust Stock', description: 'Can record manual count adjustments and waste' },
  { key: 'inventory.suppliers', category: 'Inventory', label: 'Manage Suppliers', description: 'Can add and update vendor records' },

  // Accounting
  { key: 'accounting.accounts.view', category: 'Accounting', label: 'View Chart of Accounts', description: 'Can review account hierarchy' },
  { key: 'accounting.accounts.manage', category: 'Accounting', label: 'Manage Accounts', description: 'Can add or edit ledger accounts' },
  { key: 'accounting.journal.view', category: 'Accounting', label: 'View Journal Entries', description: 'Can view journal transactions' },
  { key: 'accounting.journal.post', category: 'Accounting', label: 'Post Manual Entries', description: 'Can post manual adjusting journal entries' },
  { key: 'accounting.journal.edit', category: 'Accounting', label: 'Edit Journal Entries', description: 'Can edit journal entries with audit revision tracking' },
  { key: 'accounting.journal.reverse', category: 'Accounting', label: 'Reverse Entries', description: 'Can reverse posted journal entries' },
  { key: 'accounting.audit.view', category: 'Accounting', label: 'View Audit History', description: 'Can view journal revision history and audit details' },
  { key: 'accounting.transfers', category: 'Accounting', label: 'Liquidity Transfers', description: 'Can execute internal liquidity transfers between cash and bank' },
  { key: 'accounting.reports.view', category: 'Accounting', label: 'View Financial Reports', description: 'Can access Trial Balance, P&L, Balance Sheet' },
  { key: 'accounting.reports.export', category: 'Accounting', label: 'Export Reports', description: 'Can export reports to Excel/PDF' },

  // Purchases & Supplier Bills
  { key: 'purchases.view', category: 'Purchases', label: 'View Purchases', description: 'Can review supplier bills and purchase invoices' },
  { key: 'purchases.create', category: 'Purchases', label: 'Record Purchases', description: 'Can record supplier bills and expenses' },
  { key: 'purchases.edit', category: 'Purchases', label: 'Edit Purchases', description: 'Can modify purchase bills' },
  { key: 'purchases.pay', category: 'Purchases', label: 'Pay Bills', description: 'Can record payments for supplier bills' },

  // Expenses & Recurring Expenses
  { key: 'expenses.view', category: 'Expenses', label: 'View Expenses', description: 'Can view operational expenses' },
  { key: 'expenses.create', category: 'Expenses', label: 'Record Expenses', description: 'Can record operational expenses' },
  { key: 'expenses.recurring_manage', category: 'Expenses', label: 'Manage Recurring Expenses', description: 'Can setup, pause, and process recurring expenses' },

  // Invoicing
  { key: 'invoicing.view', category: 'Invoicing', label: 'View Invoices', description: 'Can view issued tax invoices' },
  { key: 'invoicing.create', category: 'Invoicing', label: 'Create Invoices', description: 'Can issue formal commercial/tax invoices' },
  { key: 'invoicing.edit', category: 'Invoicing', label: 'Edit Drafts', description: 'Can modify draft invoices before issuance' },
  { key: 'invoicing.cancel', category: 'Invoicing', label: 'Cancel Invoices', description: 'Can cancel or void unpaid invoices' },

  // Analytics
  { key: 'analytics.sales.view', category: 'Analytics', label: 'View Sales KPIs', description: 'Can see sales trends and best sellers' },
  { key: 'analytics.financial.view', category: 'Analytics', label: 'View Owner Dashboard', description: 'Can view revenue, margins, and profit' },
  { key: 'analytics.inventory.view', category: 'Analytics', label: 'Inventory Insights', description: 'Can view stock valuation and fast movers' },
];

export const STANDARD_BAHRAIN_ACCOUNTS = [
  // ASSETS (1000 - 1999)
  { code: '1010', name: 'Cash on Hand', category: AccountCategory.ASSET, normalBalance: NormalBalance.DEBIT, isSystem: true },
  { code: '1020', name: 'Bank Account (BenefitPay / NBB)', category: AccountCategory.ASSET, normalBalance: NormalBalance.DEBIT, isSystem: true },
  { code: '1030', name: 'Petty Cash', category: AccountCategory.ASSET, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '1200', name: 'Accounts Receivable', category: AccountCategory.ASSET, normalBalance: NormalBalance.DEBIT, isSystem: true },
  { code: '1300', name: 'Merchandise Inventory', category: AccountCategory.ASSET, normalBalance: NormalBalance.DEBIT, isSystem: true },

  // LIABILITIES (2000 - 2999)
  { code: '2010', name: 'Accounts Payable', category: AccountCategory.LIABILITY, normalBalance: NormalBalance.CREDIT, isSystem: true },
  { code: '2020', name: 'Accrued Expenses Payable', category: AccountCategory.LIABILITY, normalBalance: NormalBalance.CREDIT, isSystem: true },
  { code: '2030', name: 'Employee Reimbursements Payable', category: AccountCategory.LIABILITY, normalBalance: NormalBalance.CREDIT, isSystem: true },
  { code: '2040', name: 'Due to Shareholder / Director', category: AccountCategory.LIABILITY, normalBalance: NormalBalance.CREDIT, isSystem: true },
  { code: '2100', name: 'VAT Output Tax (10% Payable to NBR)', category: AccountCategory.LIABILITY, normalBalance: NormalBalance.CREDIT, isSystem: true },
  { code: '2110', name: 'VAT Input Tax (Recoverable)', category: AccountCategory.LIABILITY, normalBalance: NormalBalance.CREDIT, isSystem: true },

  // EQUITY (3000 - 3999)
  { code: '3010', name: "Owner's Capital", category: AccountCategory.EQUITY, normalBalance: NormalBalance.CREDIT, isSystem: true },
  { code: '3020', name: 'Retained Earnings', category: AccountCategory.EQUITY, normalBalance: NormalBalance.CREDIT, isSystem: true },

  // REVENUE (4000 - 4999)
  { code: '4010', name: 'Product Sales Revenue', category: AccountCategory.REVENUE, normalBalance: NormalBalance.CREDIT, isSystem: true },
  { code: '4020', name: 'Service Revenue', category: AccountCategory.REVENUE, normalBalance: NormalBalance.CREDIT, isSystem: false },

  // COST OF GOODS SOLD (5000 - 5999)
  { code: '5010', name: 'Cost of Goods Sold (COGS)', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: true },
  { code: '5020', name: 'Inventory Write-Off & Damage', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: true },

  // OPERATING EXPENSES (6000 - 6999)
  { code: '6010', name: 'Rent Expense', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6020', name: 'Salaries & Wages', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6030', name: 'Electricity & Water (EWA)', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6040', name: 'Internet & Telecom (Batelco/Zain/stc)', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6050', name: 'Marketing & Advertising', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6060', name: 'General Office Supplies', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6090', name: 'Other Expenses', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
];

/**
 * Ensures the dedicated `5020 Inventory Write-Off & Damage` expense account exists
 * for the tenant before posting damaged return or stock write-off journal lines.
 */
export async function ensureDamagedWriteOffAccountInTx(tx: any, companyId: string) {
  return tx.account.upsert({
    where: { companyId_code: { companyId, code: '5020' } },
    update: {},
    create: {
      companyId,
      code: '5020',
      name: 'Inventory Write-Off & Damage',
      category: AccountCategory.EXPENSE,
      normalBalance: NormalBalance.DEBIT,
      isSystem: true,
    },
  });
}

const CONTROL_ACCOUNT_SPECS: Record<
  string,
  { name: string; category: AccountCategory; normalBalance: NormalBalance; groupKey: string }
> = {
  '2010': { name: 'Accounts Payable', category: AccountCategory.LIABILITY, normalBalance: NormalBalance.CREDIT, groupKey: 'LIAB_TRADE_AP' },
  '2020': { name: 'Accrued Expenses Payable', category: AccountCategory.LIABILITY, normalBalance: NormalBalance.CREDIT, groupKey: 'LIAB_OTHER_CURRENT' },
  '2030': { name: 'Employee Reimbursements Payable', category: AccountCategory.LIABILITY, normalBalance: NormalBalance.CREDIT, groupKey: 'LIAB_OTHER_CURRENT' },
  '2040': { name: 'Due to Shareholder / Director', category: AccountCategory.LIABILITY, normalBalance: NormalBalance.CREDIT, groupKey: 'LIAB_OTHER_CURRENT' },
  '3010': { name: "Owner's Capital", category: AccountCategory.EQUITY, normalBalance: NormalBalance.CREDIT, groupKey: 'EQ_CAPITAL' },
};

/**
 * Idempotently ensures a system control account (`2010`, `2020`, `2030`, `2040`, `3010`)
 * exists for existing tenants that onboarded prior to its introduction.
 */
export async function ensureSystemControlAccountInTx(tx: any, companyId: string, code: string) {
  const existing = await tx.account.findUnique({
    where: { companyId_code: { companyId, code } },
  });
  if (existing) return existing;
  const spec = CONTROL_ACCOUNT_SPECS[code];
  if (!spec) return null;
  const group = await tx.accountGroup.findFirst({
    where: {
      companyId,
      rootType: spec.category === AccountCategory.EQUITY ? 'EQUITY' : 'LIABILITY',
    },
    orderBy: { sortOrder: 'asc' },
  });
  return tx.account.upsert({
    where: { companyId_code: { companyId, code } },
    update: {},
    create: {
      companyId,
      code,
      name: spec.name,
      category: spec.category,
      normalBalance: spec.normalBalance,
      groupId: group?.id ?? null,
      isSystem: true,
    },
  });
}

export async function ensurePayablesAndFundingAccountsInTx(tx: any, companyId: string) {
  for (const code of ['2020', '2030', '2040', '3010']) {
    await ensureSystemControlAccountInTx(tx, companyId, code);
  }
}

export interface DefaultAccountGroupSpec {
  key: string;
  name: string;
  code: string;
  parentKey?: string;
  rootType: 'ASSET' | 'LIABILITY' | 'EQUITY' | 'INCOME' | 'EXPENSE';
  normalBalance: 'DEBIT' | 'CREDIT';
  reportType: 'BALANCE_SHEET' | 'PROFIT_LOSS';
  sortOrder: number;
}

export const DEFAULT_ACCOUNT_GROUPS: DefaultAccountGroupSpec[] = [
  // 5 Root Groups
  { key: 'ROOT_ASSET', name: 'Assets', code: '1000', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 1 },
  { key: 'ROOT_LIABILITY', name: 'Liabilities', code: '2000', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 2 },
  { key: 'ROOT_EQUITY', name: 'Equity', code: '3000', rootType: 'EQUITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 3 },
  { key: 'ROOT_INCOME', name: 'Income', code: '4000', rootType: 'INCOME', normalBalance: 'CREDIT', reportType: 'PROFIT_LOSS', sortOrder: 4 },
  { key: 'ROOT_EXPENSE', name: 'Expenses', code: '5000', rootType: 'EXPENSE', normalBalance: 'DEBIT', reportType: 'PROFIT_LOSS', sortOrder: 5 },

  // Assets Subgroups
  { key: 'ASSET_CURRENT', name: 'Current Assets', code: '1100', parentKey: 'ROOT_ASSET', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 10 },
  { key: 'ASSET_TRADE_AR', name: 'Trade Receivables', code: '1200G', parentKey: 'ASSET_CURRENT', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 11 },
  { key: 'ASSET_CASH', name: 'Cash-in-Hand', code: '1010G', parentKey: 'ASSET_CURRENT', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 12 },
  { key: 'ASSET_BANK', name: 'Bank Accounts', code: '1020G', parentKey: 'ASSET_CURRENT', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 13 },
  { key: 'ASSET_INVENTORY', name: 'Inventory', code: '1300G', parentKey: 'ASSET_CURRENT', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 14 },
  { key: 'ASSET_INPUT_VAT', name: 'Input VAT Recoverable', code: '1400G', parentKey: 'ASSET_CURRENT', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 15 },
  { key: 'ASSET_OTHER_CURRENT', name: 'Other Current Assets', code: '1500G', parentKey: 'ASSET_CURRENT', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 16 },
  { key: 'ASSET_NON_CURRENT', name: 'Non-current Assets', code: '1600G', parentKey: 'ROOT_ASSET', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 20 },
  { key: 'ASSET_PPE', name: 'Property, Plant & Equipment', code: '1610G', parentKey: 'ASSET_NON_CURRENT', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 21 },
  { key: 'ASSET_VEHICLES', name: 'Vehicles', code: '1620G', parentKey: 'ASSET_NON_CURRENT', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 22 },
  { key: 'ASSET_FURNITURE', name: 'Furniture & Fixtures', code: '1630G', parentKey: 'ASSET_NON_CURRENT', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 23 },
  { key: 'ASSET_ACC_DEP', name: 'Accumulated Depreciation', code: '1690G', parentKey: 'ASSET_NON_CURRENT', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 24 },

  // Liabilities Subgroups
  { key: 'LIAB_CURRENT', name: 'Current Liabilities', code: '2000G', parentKey: 'ROOT_LIABILITY', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 30 },
  { key: 'LIAB_TRADE_AP', name: 'Trade Payables', code: '2010G', parentKey: 'LIAB_CURRENT', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 31 },
  { key: 'LIAB_VAT_OUT', name: 'Output VAT Payable', code: '2100G', parentKey: 'LIAB_CURRENT', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 32 },
  { key: 'LIAB_CUST_ADV', name: 'Customer Advances', code: '2200G', parentKey: 'LIAB_CURRENT', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 33 },
  { key: 'LIAB_OTHER_CURRENT', name: 'Other Current Liabilities', code: '2300G', parentKey: 'LIAB_CURRENT', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 34 },
  { key: 'LIAB_NON_CURRENT', name: 'Non-current Liabilities', code: '2500G', parentKey: 'ROOT_LIABILITY', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 40 },
  { key: 'LIAB_LOANS', name: 'Long-term Loans', code: '2510G', parentKey: 'LIAB_NON_CURRENT', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 41 },
  { key: 'LIAB_OTHER_LT', name: 'Other Long-term Liabilities', code: '2520G', parentKey: 'LIAB_NON_CURRENT', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 42 },

  // Equity Subgroups
  { key: 'EQ_CAPITAL', name: "Owner's Capital", code: '3010G', parentKey: 'ROOT_EQUITY', rootType: 'EQUITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 50 },
  { key: 'EQ_RETAINED', name: 'Retained Earnings', code: '3020G', parentKey: 'ROOT_EQUITY', rootType: 'EQUITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 51 },
  { key: 'EQ_OTHER', name: 'Other Equity', code: '3090G', parentKey: 'ROOT_EQUITY', rootType: 'EQUITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 52 },

  // Income Subgroups
  { key: 'INC_OPERATING', name: 'Operating Income', code: '4000G', parentKey: 'ROOT_INCOME', rootType: 'INCOME', normalBalance: 'CREDIT', reportType: 'PROFIT_LOSS', sortOrder: 60 },
  { key: 'INC_OTHER', name: 'Other Income', code: '4500G', parentKey: 'ROOT_INCOME', rootType: 'INCOME', normalBalance: 'CREDIT', reportType: 'PROFIT_LOSS', sortOrder: 61 },

  // Expenses Subgroups
  { key: 'EXP_DIRECT', name: 'Direct Expenses', code: '5000G', parentKey: 'ROOT_EXPENSE', rootType: 'EXPENSE', normalBalance: 'DEBIT', reportType: 'PROFIT_LOSS', sortOrder: 70 },
  { key: 'EXP_INDIRECT', name: 'Indirect Expenses', code: '6000G', parentKey: 'ROOT_EXPENSE', rootType: 'EXPENSE', normalBalance: 'DEBIT', reportType: 'PROFIT_LOSS', sortOrder: 71 },
  { key: 'EXP_FINANCE', name: 'Finance Costs', code: '6800G', parentKey: 'ROOT_EXPENSE', rootType: 'EXPENSE', normalBalance: 'DEBIT', reportType: 'PROFIT_LOSS', sortOrder: 72 },
];

const DEFAULT_ACCOUNT_TO_GROUP_KEY: Record<string, string> = {
  '1010': 'ASSET_CASH',
  '1030': 'ASSET_CASH',
  '1020': 'ASSET_BANK',
  '1200': 'ASSET_TRADE_AR',
  '1300': 'ASSET_INVENTORY',
  '2010': 'LIAB_TRADE_AP',
  '2020': 'LIAB_OTHER_CURRENT',
  '2030': 'LIAB_OTHER_CURRENT',
  '2040': 'LIAB_OTHER_CURRENT',
  '2100': 'LIAB_VAT_OUT',
  '2110': 'LIAB_VAT_OUT',
  '3010': 'EQ_CAPITAL',
  '3020': 'EQ_RETAINED',
  '4010': 'INC_OPERATING',
  '4020': 'INC_OPERATING',
  '5010': 'EXP_DIRECT',
  '5020': 'EXP_DIRECT',
};

/**
 * Idempotently seeds the 5 root AccountGroups and default subgroups for a tenant,
 * and maps any ungrouped General Ledger accounts onto their default group.
 */
export async function ensureAccountGroupsAndMapAccountsInTx(tx: any, companyId: string) {
  const existing = await tx.accountGroup.findMany({
    where: { companyId },
  });

  const byKey = new Map<string, any>();
  const byNameParent = new Map<string, any>();
  for (const g of existing) {
    byNameParent.set(`${g.name}::${g.parentGroupId ?? 'ROOT'}`, g);
  }

  // Resolve specs iteratively by tree level so each depth inserts in a single batch RTT on remote Postgres
  let pending = [...DEFAULT_ACCOUNT_GROUPS];
  while (pending.length > 0) {
    const nextWave: DefaultAccountGroupSpec[] = [];
    const deferred: DefaultAccountGroupSpec[] = [];

    for (const spec of pending) {
      if (spec.parentKey && !byKey.has(spec.parentKey)) {
        deferred.push(spec);
        continue;
      }
      const parentId = spec.parentKey ? byKey.get(spec.parentKey)?.id ?? null : null;
      const lookupKey = `${spec.name}::${parentId ?? 'ROOT'}`;
      const existingNode = byNameParent.get(lookupKey);
      if (existingNode) {
        byKey.set(spec.key, existingNode);
      } else {
        nextWave.push(spec);
      }
    }

    if (nextWave.length === 0) {
      break;
    }

    const toCreate = nextWave.map((spec) => ({
      companyId,
      name: spec.name,
      code: spec.code,
      parentGroupId: spec.parentKey ? byKey.get(spec.parentKey)?.id ?? null : null,
      rootType: spec.rootType,
      normalBalance: spec.normalBalance,
      reportType: spec.reportType,
      sortOrder: spec.sortOrder,
      isSystem: true,
      isActive: true,
    }));

    if (typeof tx.accountGroup.createManyAndReturn === 'function') {
      const created = await tx.accountGroup.createManyAndReturn({ data: toCreate });
      for (const spec of nextWave) {
        const parentId = spec.parentKey ? byKey.get(spec.parentKey)?.id ?? null : null;
        const match = created.find(
          (g: any) => g.name === spec.name && (g.parentGroupId ?? null) === parentId
        );
        if (match) {
          byNameParent.set(`${spec.name}::${parentId ?? 'ROOT'}`, match);
          byKey.set(spec.key, match);
        }
      }
    } else {
      for (let i = 0; i < nextWave.length; i++) {
        const spec = nextWave[i];
        const data = toCreate[i];
        const node = await tx.accountGroup.create({ data });
        byNameParent.set(`${spec.name}::${data.parentGroupId ?? 'ROOT'}`, node);
        byKey.set(spec.key, node);
      }
    }

    pending = deferred;
  }

  const ungrouped = await tx.account.findMany({
    where: { companyId, groupId: null },
  });

  const idsByGroupId = new Map<string, string[]>();
  for (const acc of ungrouped) {
    let groupKey = DEFAULT_ACCOUNT_TO_GROUP_KEY[acc.code];
    if (!groupKey) {
      switch (acc.category) {
        case AccountCategory.ASSET:
          groupKey = 'ASSET_OTHER_CURRENT';
          break;
        case AccountCategory.LIABILITY:
          groupKey = 'LIAB_OTHER_CURRENT';
          break;
        case AccountCategory.EQUITY:
          groupKey = 'EQ_OTHER';
          break;
        case AccountCategory.REVENUE:
          groupKey = 'INC_OPERATING';
          break;
        case AccountCategory.EXPENSE:
          groupKey = acc.code.startsWith('5') ? 'EXP_DIRECT' : 'EXP_INDIRECT';
          break;
      }
    }
    const targetGroup = byKey.get(groupKey);
    if (targetGroup) {
      const list = idsByGroupId.get(targetGroup.id) ?? [];
      list.push(acc.id);
      idsByGroupId.set(targetGroup.id, list);
    }
  }

  for (const [groupId, accIds] of idsByGroupId.entries()) {
    if (typeof tx.account.updateMany === 'function') {
      await tx.account.updateMany({
        where: { id: { in: accIds } },
        data: { groupId },
      });
    } else {
      for (const accId of accIds) {
        await tx.account.update({
          where: { id: accId },
          data: { groupId },
        });
      }
    }
  }

  return byKey;
}
