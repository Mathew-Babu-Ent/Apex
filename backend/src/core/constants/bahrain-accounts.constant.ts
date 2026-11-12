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

  // OPERATING EXPENSES (6000 - 6999)
  { code: '6010', name: 'Rent Expense', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6020', name: 'Salaries & Wages', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6030', name: 'Electricity & Water (EWA)', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6040', name: 'Internet & Telecom (Batelco/Zain/stc)', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6050', name: 'Marketing & Advertising', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6060', name: 'General Office Supplies', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
  { code: '6090', name: 'Other Expenses', category: AccountCategory.EXPENSE, normalBalance: NormalBalance.DEBIT, isSystem: false },
];
