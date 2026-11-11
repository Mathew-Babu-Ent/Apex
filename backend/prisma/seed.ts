import { PrismaClient, AccountCategory, NormalBalance, MembershipStatus } from '@prisma/client';
import bcrypt from 'bcrypt';
import { loadBackendEnv, resolvePrismaDatasourceUrl } from '../src/core/config/env.js';

loadBackendEnv();
const datasourceUrl = resolvePrismaDatasourceUrl(process.env.DATABASE_URL);
const prisma = new PrismaClient(
  datasourceUrl ? { datasources: { db: { url: datasourceUrl } } } : undefined
);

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
];

async function main() {
  console.log('🌱 Starting Apex Database Seeding...');

  // 1. Seed System Permissions
  console.log('🔑 Seeding System Permissions...');
  for (const perm of SYSTEM_PERMISSIONS) {
    await prisma.permission.upsert({
      where: { key: perm.key },
      update: perm,
      create: perm,
    });
  }

  if (process.env.SEED_DEMO !== 'true') {
    console.log('✨ System permissions seeded successfully.');
    console.log('💡 Skipped demo company & sample users (Clean Slate). To seed mock data, run: SEED_DEMO=true npm run prisma:seed');
    return;
  }

  // 2. Create Demo Company
  console.log('🏢 Creating Demo Company: Apex Retail W.L.L. (Bahrain)...');
  const company = await prisma.company.upsert({
    where: { id: '00000000-0000-0000-0000-000000000001' },
    update: {},
    create: {
      id: '00000000-0000-0000-0000-000000000001',
      name: 'Apex Retail W.L.L.',
      legalName: 'Apex Business Solutions W.L.L.',
      crNumber: '109283-1',
      vatNumber: '200019283700002',
      currency: 'BHD',
      currencyDecimals: 3,
      country: 'BHR',
      timezone: 'Asia/Bahrain',
      hasInventory: true,
    },
  });

  // 3. Seed Chart of Accounts for Demo Company
  console.log('📊 Seeding Bahrain Chart of Accounts...');
  const accountMap = new Map<string, string>();
  for (const acc of STANDARD_BAHRAIN_ACCOUNTS) {
    const createdAcc = await prisma.account.upsert({
      where: {
        companyId_code: {
          companyId: company.id,
          code: acc.code,
        },
      },
      update: acc,
      create: {
        companyId: company.id,
        ...acc,
      },
    });
    accountMap.set(acc.code, createdAcc.id);
  }

  // 4. Create Standard Roles
  console.log('🛡️  Creating Discord-Style Roles...');
  const allPermissions = await prisma.permission.findMany();

  const ownerRole = await prisma.role.upsert({
    where: { companyId_name: { companyId: company.id, name: 'Owner' } },
    update: {},
    create: {
      companyId: company.id,
      name: 'Owner',
      description: 'Complete administration and full company ownership',
      priority: 0,
      colorHex: 0x6366f1, // Indigo
      isSystem: true,
      permissions: {
        create: allPermissions.map((p) => ({ permissionId: p.id })),
      },
    },
  });

  const cashierPermissions = allPermissions.filter((p) =>
    ['sales.view', 'sales.create', 'sales.discount', 'invoicing.view', 'invoicing.create', 'inventory.view'].includes(p.key)
  );

  const cashierRole = await prisma.role.upsert({
    where: { companyId_name: { companyId: company.id, name: 'Cashier' } },
    update: {},
    create: {
      companyId: company.id,
      name: 'Cashier',
      description: 'Frontline POS register operation, sales checkout and customer receipts',
      priority: 50,
      colorHex: 0x10b981, // Emerald Green
      isSystem: true,
      permissions: {
        create: cashierPermissions.map((p) => ({ permissionId: p.id })),
      },
    },
  });

  const accountantPermissions = allPermissions.filter((p) =>
    p.category === 'Accounting' || p.category === 'Invoicing' || p.key.startsWith('analytics.')
  );

  const accountantRole = await prisma.role.upsert({
    where: { companyId_name: { companyId: company.id, name: 'Accountant' } },
    update: {},
    create: {
      companyId: company.id,
      name: 'Accountant',
      description: 'Full accounting, trial balance, P&L, balance sheet, and tax filing review',
      priority: 30,
      colorHex: 0x3b82f6, // Blue
      isSystem: true,
      permissions: {
        create: accountantPermissions.map((p) => ({ permissionId: p.id })),
      },
    },
  });

  // 5. Create Demo Users
  console.log('👤 Creating Demo Users...');
  const passwordHash = await bcrypt.hash('Apex2026Secure!', 10);

  // Owner User
  const ownerUser = await prisma.user.upsert({
    where: { email: 'owner@apex.bh' },
    update: {},
    create: {
      email: 'owner@apex.bh',
      fullName: 'Tariq Al-Mansoor',
      passwordHash,
      phone: '+973 39123456',
      isMfaEnabled: true,
    },
  });

  const ownerMembership = await prisma.companyMembership.upsert({
    where: { companyId_userId: { companyId: company.id, userId: ownerUser.id } },
    update: {},
    create: {
      companyId: company.id,
      userId: ownerUser.id,
      status: MembershipStatus.ACTIVE,
    },
  });

  await prisma.membershipRole.upsert({
    where: { membershipId_roleId: { membershipId: ownerMembership.id, roleId: ownerRole.id } },
    update: {},
    create: { membershipId: ownerMembership.id, roleId: ownerRole.id },
  });

  // Cashier User
  const cashierUser = await prisma.user.upsert({
    where: { email: 'cashier@apex.bh' },
    update: {},
    create: {
      email: 'cashier@apex.bh',
      fullName: 'Fatima Hasan',
      passwordHash,
      phone: '+973 36987654',
    },
  });

  const cashierMembership = await prisma.companyMembership.upsert({
    where: { companyId_userId: { companyId: company.id, userId: cashierUser.id } },
    update: {},
    create: {
      companyId: company.id,
      userId: cashierUser.id,
      status: MembershipStatus.ACTIVE,
    },
  });

  await prisma.membershipRole.upsert({
    where: { membershipId_roleId: { membershipId: cashierMembership.id, roleId: cashierRole.id } },
    update: {},
    create: { membershipId: cashierMembership.id, roleId: cashierRole.id },
  });

  // External Accountant (JIT Expiring Access: 60 Days)
  const accountantUser = await prisma.user.upsert({
    where: { email: 'accountant@audit.bh' },
    update: {},
    create: {
      email: 'accountant@audit.bh',
      fullName: 'KPMG External Auditor',
      passwordHash,
      phone: '+973 17500000',
    },
  });

  const expiryDate = new Date();
  expiryDate.setDate(expiryDate.getDate() + 60); // 60 days temporary JIT access

  const accountantMembership = await prisma.companyMembership.upsert({
    where: { companyId_userId: { companyId: company.id, userId: accountantUser.id } },
    update: { expiresAt: expiryDate },
    create: {
      companyId: company.id,
      userId: accountantUser.id,
      status: MembershipStatus.ACTIVE,
      expiresAt: expiryDate,
    },
  });

  await prisma.membershipRole.upsert({
    where: { membershipId_roleId: { membershipId: accountantMembership.id, roleId: accountantRole.id } },
    update: {},
    create: { membershipId: accountantMembership.id, roleId: accountantRole.id },
  });

  // 6. Seed Sample Products (matching Flutter mock_data.dart)
  console.log('📦 Seeding Products & Stock...');
  const sampleProducts = [
    { name: 'Specialty Espresso Beans 1kg', sku: 'ESP-1KG', barcode: '6084001234567', purchaseCost: 4.500, sellingPrice: 9.000, stock: 50, threshold: 10 },
    { name: 'Organic Almond Milk 1L', sku: 'MILK-ALM', barcode: '6084001234568', purchaseCost: 0.850, sellingPrice: 1.800, stock: 35, threshold: 12 },
    { name: 'Artisan Sourdough Loaf', sku: 'BAKE-SOUR', barcode: '6084001234569', purchaseCost: 0.600, sellingPrice: 1.500, stock: 20, threshold: 5 },
    { name: 'Ceramic Pour-Over Mug 350ml', sku: 'MUG-350', barcode: '6084001234570', purchaseCost: 2.200, sellingPrice: 5.500, stock: 15, threshold: 5 },
  ];

  for (const p of sampleProducts) {
    await prisma.product.upsert({
      where: { companyId_sku: { companyId: company.id, sku: p.sku } },
      update: {},
      create: {
        companyId: company.id,
        name: p.name,
        sku: p.sku,
        barcode: p.barcode,
        purchaseCost: p.purchaseCost,
        sellingPrice: p.sellingPrice,
        stockQuantity: p.stock,
        reorderThreshold: p.threshold,
        taxRate: 0.10, // 10% Bahrain VAT
      },
    });
  }

  // 7. Seed Document Sequences
  console.log('🔢 Seeding Gapless Document Sequences for 2026...');
  const currentYear = new Date().getFullYear();
  for (const docType of ['INVOICE', 'RECEIPT', 'JOURNAL_ENTRY']) {
    await prisma.documentSequence.upsert({
      where: { companyId_docType_year: { companyId: company.id, docType, year: currentYear } },
      update: {},
      create: { companyId: company.id, docType, year: currentYear, currentValue: 100 },
    });
  }

  console.log('✅ Seeding completed successfully!');
  console.log('\nDemo Logins (Password for all: Apex2026Secure!):');
  console.log('• Owner:      owner@apex.bh (Full Admin)');
  console.log('• Cashier:    cashier@apex.bh (POS & Sales)');
  console.log('• Accountant: accountant@audit.bh (JIT 60-day temporary access)');
}

main()
  .catch((e) => {
    console.error('❌ Seeding error:', e);
    process.exit(1);
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
