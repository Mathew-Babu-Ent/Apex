import bcrypt from 'bcrypt';
import Decimal from 'decimal.js';
import { loadBackendEnv } from '../src/core/config/env.js';
import { rawPrisma } from '../src/core/database/prisma.client.js';
import { AuthService } from '../src/modules/auth/auth.service.js';
import { LegalService, CURRENT_TERMS_VERSION } from '../src/modules/legal/legal.service.js';
import { InventoryService } from '../src/modules/inventory/inventory.service.js';
import { InvoicingService } from '../src/modules/invoicing/invoicing.service.js';
import { JournalService } from '../src/modules/accounting/journal.service.js';

loadBackendEnv();

const E2E_EMAIL = 'e2e-owner@apex.bh';
const E2E_PASSWORD = 'ApexE2E!Pass2026';

async function main() {
  const existingUser = await rawPrisma.user.findUnique({
    where: { email: E2E_EMAIL },
    include: { memberships: true },
  });

  if (existingUser) {
    console.log('✅ E2E seed user already present; skipping duplicate seed.');
    return;
  }

  console.log('🌱 Seeding isolated E2E test workspace...');
  const reg = await AuthService.registerCompany({
    companyName: 'Apex E2E Trading W.L.L.',
    legalName: 'Apex E2E Trading W.L.L.',
    crNumber: 'CR-E2E-2026',
    vatNumber: '200012345600002',
    address: 'Manama, Kingdom of Bahrain',
    ownerFullName: 'E2E Test Owner',
    ownerEmail: E2E_EMAIL,
    ownerPassword: E2E_PASSWORD,
    ownerPhone: '+97333000001',
  });

  const companyId = reg.company.id;
  const userId = reg.user.id;

  await LegalService.acceptTerms({
    userId,
    version: CURRENT_TERMS_VERSION,
    ipAddress: '127.0.0.1',
    userAgent: 'Apex-E2E-Seed/1.2.1',
  });

  // Post initial capital injection so Financial Overview / COA show real non-zero balances
  await JournalService.postEntry({
    companyId,
    userId,
    description: 'Initial Owner Capital Funding',
    referenceType: 'MANUAL',
    lines: [
      {
        accountCode: '1010',
        debit: new Decimal('5000.000'),
        credit: new Decimal(0),
        description: 'Cash capital deposit',
      },
      {
        accountCode: '3010',
        debit: new Decimal(0),
        credit: new Decimal('5000.000'),
        description: 'Owner capital contribution',
      },
    ],
  });

  // Create seeded inventory items + initial stock movements
  const p1 = await InventoryService.createProduct(companyId, userId, {
    name: 'Arabic Coffee Blend 1kg',
    sku: 'PR-001',
    barcode: '628100000001',
    categoryName: 'Beverages',
    unit: 'bag',
    purchaseCost: 4.5,
    sellingPrice: 8.5,
    initialStock: 25,
    reorderThreshold: 5,
    taxRate: 0.10,
    paymentMethod: 'CASH',
    inlineSupplier: {
      name: 'Al-Manama Wholesale',
      contactPerson: 'Ali Hassan',
      phone: '+97339001122',
    },
    note: 'E2E Initial Stock Receipt',
  });

  await InventoryService.createProduct(companyId, userId, {
    name: 'Espresso Cup Set',
    sku: 'PR-002',
    barcode: '628100000002',
    categoryName: 'Tableware',
    unit: 'set',
    purchaseCost: 6.0,
    sellingPrice: 12.0,
    initialStock: 15,
    reorderThreshold: 3,
    taxRate: 0.10,
    paymentMethod: 'CASH',
    note: 'E2E Ceramic Set',
  });

  // Create a seeded B2B customer + Tax Invoice so Invoicing & P&L / Receivables are populated
  const dueDate = new Date(Date.now() + 14 * 86400 * 1000).toISOString();
  await InvoicingService.createInvoice(companyId, userId, {
    inlineCustomer: {
      name: 'Gulf Hospitality W.L.L.',
      category: 'CORPORATE',
      email: 'ap@gulfhospitality.bh',
      phone: '+97317009900',
    },
    dueDate,
    subject: 'Monthly Coffee Supply',
    paymentTerms: 'Net 14',
    lines: [
      {
        productId: p1.id,
        description: 'Arabic Coffee Blend 1kg',
        quantity: 4,
        unitPrice: 8.5,
        taxRate: 0.10,
      },
    ],
    notes: 'E2E Seeded Tax Invoice',
  });

  const adminEmail = 'e2e-admin@apex.bh';
  const adminHash = await bcrypt.hash('ApexAdminE2E!2026', 10);
  await rawPrisma.platformAdmin.upsert({
    where: { email: adminEmail },
    update: { passwordHash: adminHash, isActive: true },
    create: {
      email: adminEmail,
      passwordHash: adminHash,
      fullName: 'E2E Platform Admin',
      isActive: true,
    },
  });

  console.log(`✅ E2E seed complete for company ${companyId} (${E2E_EMAIL})`);
}

main()
  .catch((err) => {
    console.error('❌ E2E seed failed:', err);
    process.exit(1);
  })
  .finally(async () => {
    await rawPrisma.$disconnect();
  });
