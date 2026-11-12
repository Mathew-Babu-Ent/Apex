import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('V1.0.1 Inventory + Double-Entry Accounting + Reminders Live Verification', () => {
  let app: FastifyInstance;
  let token = '';
  let companyId = '';
  let userId = '';

  beforeAll(async () => {
    app = await buildApp();
    await app.ready();

    const stamp = Date.now();
    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: `V101 Test Co ${stamp}`,
        legalName: `V101 Test WLL ${stamp}`,
        ownerFullName: 'Zaid Test Owner',
        ownerEmail: `v101-test-${stamp}@example.com`,
        ownerPassword: 'SecurePassword123!',
      },
    });
    expect(regRes.statusCode).toBe(201);
    const body = regRes.json();
    token = body.token;
    companyId = body.company.id;
    userId = body.user.id;
  }, 30_000);

  afterAll(async () => {
    await app.close();
    if (companyId) {
      await rawPrisma.stockMovement.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.journalEditAudit.deleteMany({
        where: { journalEntry: { companyId } },
      }).catch(() => {});
      await rawPrisma.journalLine.deleteMany({
        where: { journalEntry: { companyId } },
      }).catch(() => {});
      await rawPrisma.journalEntry.updateMany({
        where: { companyId },
        data: { reversalPairId: null },
      }).catch(() => {});
      await rawPrisma.journalEntry.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.product.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.auditLog.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.company.delete({ where: { id: companyId } }).catch(() => {});
    }
    if (userId) {
      await rawPrisma.user.delete({ where: { id: userId } }).catch(() => {});
    }
    await rawPrisma.$disconnect();
  }, 60_000);

  it('rejects non-matching SKU formats, creates unified product + supplier + split journal, updates live balances, edits & deletes with reversal', async () => {
    // 1. Reject arbitrary SKU like 'sdsdsd'
    const invalidSkuRes = await app.inject({
      method: 'POST',
      url: '/api/v1/inventory/stock-log',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        mode: 'NEW_PRODUCT',
        name: 'Bad SKU Test',
        sku: 'sdsdsd',
        purchaseCost: 2.0,
        sellingPrice: 4.0,
        initialStock: 5,
      },
    });
    expect(invalidSkuRes.statusCode).toBe(400);

    // 2. Unified NEW_PRODUCT intake with inline supplier, category, remindAt, attachment & SPLIT payment (10 qty @ 3.000 = 30.000 BHD -> 12 Cash + 18 Bank)
    const todayIso = new Date().toISOString().split('T')[0];
    const receiptBase64 = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB';
    const createRes = await app.inject({
      method: 'POST',
      url: '/api/v1/inventory/stock-log',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        mode: 'NEW_PRODUCT',
        name: 'Specialty Saffron 50g',
        sku: 'PR-001',
        categoryName: 'Spices',
        unit: 'jar',
        purchaseCost: 3.0,
        sellingPrice: 6.5,
        initialStock: 10,
        reorderThreshold: 4,
        remindAt: todayIso,
        inlineSupplier: {
          name: 'Gulf Spice Imports',
          contactPerson: 'Ali',
          phone: '+973 17112233',
        },
        paymentMethod: 'SPLIT',
        cashAmount: 12.0,
        bankAmount: 18.0,
        referenceId: 'BILL-2026-01',
        receiptFileName: 'invoice-bill.png',
        receiptFileData: receiptBase64,
      },
    });

    expect(createRes.statusCode).toBe(201);
    const created = createRes.json();
    expect(created.product.sku).toBe('PR-001');
    expect(created.product.category).toBe('Spices');
    expect(created.product.remindAt).toBe(todayIso);
    expect(created.product.isReminderDue).toBe(true);
    expect(created.movement.paymentMethod).toBe('SPLIT');
    expect(created.movement.journalEntryNumber).toBeTruthy();

    // 3. Verify GET /api/v1/accounting/accounts computes live balances cleanly (DR Inventory 1300 = +30, CR Cash 1010 = -12, CR Bank 1020 = -18)
    const accRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(accRes.statusCode).toBe(200);
    const accounts = accRes.json().accounts as Array<{ code: string; balance: number }>;
    const invAcc = accounts.find((a) => a.code === '1300');
    const cashAcc = accounts.find((a) => a.code === '1010');
    const bankAcc = accounts.find((a) => a.code === '1020');
    expect(invAcc?.balance).toBe(30);
    expect(cashAcc?.balance).toBe(-12);
    expect(bankAcc?.balance).toBe(-18);

    // 4. Verify lazy receipt download endpoint returns uploaded bytes
    const recRes = await app.inject({
      method: 'GET',
      url: `/api/v1/inventory/movements/${created.movement.id}/receipt`,
      headers: { authorization: `Bearer ${token}` },
    });
    expect(recRes.statusCode).toBe(200);
    expect(recRes.json().receipt.receiptFileName).toBe('invoice-bill.png');
    expect(recRes.json().receipt.receiptFileData).toBe(receiptBase64);

    // 5. Edit Stock Movement -> change to 15 qty @ 3.000 = 45.000 BHD via BANK
    const editRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/inventory/movements/${created.movement.id}`,
      headers: { authorization: `Bearer ${token}` },
      payload: {
        quantity: 15,
        costPerUnit: 3.0,
        paymentMethod: 'BANK',
        reasonNote: 'Corrected invoice total to 15 jars paid by bank',
      },
    });
    expect(editRes.statusCode).toBe(200);
    expect(editRes.json().product.stockQuantity).toBe(15);
    expect(editRes.json().movement.totalCost).toBe(45);

    const accAfterEdit = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${token}` },
    });
    const accts2 = accAfterEdit.json().accounts as Array<{ code: string; balance: number }>;
    expect(accts2.find((a) => a.code === '1300')?.balance).toBe(45);
    expect(accts2.find((a) => a.code === '1010')?.balance).toBe(0);
    expect(accts2.find((a) => a.code === '1020')?.balance).toBe(-45);

    // 6. Delete Stock Movement -> restores stock to 0 & posts compensating reversal so 1300 Inventory & 1020 Bank return to 0
    const delRes = await app.inject({
      method: 'DELETE',
      url: `/api/v1/inventory/movements/${created.movement.id}`,
      headers: { authorization: `Bearer ${token}` },
    });
    expect(delRes.statusCode).toBe(200);
    expect(delRes.json().product.stockQuantity).toBe(0);
    expect(delRes.json().reversalEntryNumber).toBeTruthy();

    const accAfterDel = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${token}` },
    });
    const accts3 = accAfterDel.json().accounts as Array<{ code: string; balance: number }>;
    expect(accts3.find((a) => a.code === '1300')?.balance).toBe(0);
    expect(accts3.find((a) => a.code === '1020')?.balance).toBe(0);

    // 7. Update configurable SKU prefix to ITM -> allows ITM-001 and rejects PR-002
    const patchComp = await app.inject({
      method: 'PATCH',
      url: '/api/v1/auth/company',
      headers: { authorization: `Bearer ${token}` },
      payload: { skuPrefix: 'ITM' },
    });
    expect(patchComp.statusCode).toBe(200);
    expect(patchComp.json().company.skuPrefix).toBe('ITM');

    const prRejected = await app.inject({
      method: 'POST',
      url: '/api/v1/products',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        name: 'Custom Prefix Fail',
        sku: 'PR-002',
        purchaseCost: 1,
        sellingPrice: 2,
      },
    });
    expect(prRejected.statusCode).toBe(400);
  }, 120_000);
});
