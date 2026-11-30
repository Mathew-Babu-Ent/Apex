import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';
import Decimal from 'decimal.js';

describe('V1.1.0 Offline-First Disaster Simulation & Stress Test', () => {
  let app: FastifyInstance;
  let authToken: string;
  let companyId: string;
  let userId: string;
  let testProductId: string;
  let testCategoryId: string;

  beforeAll(async () => {
    app = await buildApp();
    await app.ready();

    // 1. Register test company and owner
    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Offline Stress Test Roastery W.L.L.',
        ownerEmail: `stress.owner.${Date.now()}@apex.test`,
        ownerPassword: 'Password123!',
        ownerFullName: 'Stress Test Auditor',
      },
    });

    const regJson = regRes.json();
    authToken = regJson.token;
    companyId = regJson.company.id;
    userId = regJson.user.id;

    // 2. Create product category and product with 500 initial units
    const cat = await rawPrisma.productCategory.create({
      data: {
        companyId,
        name: 'Whole Bean Coffee',
      },
    });
    testCategoryId = cat.id;

    const prod = await rawPrisma.product.create({
      data: {
        companyId,
        categoryId: cat.id,
        name: 'Ethiopia Yirgacheffe 250g',
        sku: 'PR-ETH-250',
        barcode: '6084009999991',
        purchaseCost: new Decimal(2.5),
        sellingPrice: new Decimal(5.0),
        stockQuantity: 500,
        reorderThreshold: 20,
      },
    });
    testProductId = prod.id;

    // 3. Create expense category
    const expCat = await rawPrisma.expenseCategory.create({
      data: {
        companyId,
        name: 'Store Utilities',
      },
    });
  });

  afterAll(async () => {
    if (companyId) {
      // Clean up test tenant
      await rawPrisma.saleLine.deleteMany({ where: { sale: { companyId } } });
      await rawPrisma.sale.deleteMany({ where: { companyId } });
      await rawPrisma.stockMovement.deleteMany({ where: { companyId } });
      await rawPrisma.journalLine.deleteMany({ where: { journalEntry: { companyId } } });
      await rawPrisma.journalEntry.deleteMany({ where: { companyId } });
      await rawPrisma.expense.deleteMany({ where: { companyId } });
      await rawPrisma.expenseCategory.deleteMany({ where: { companyId } });
      await rawPrisma.customer.deleteMany({ where: { companyId } });
      await rawPrisma.product.deleteMany({ where: { companyId } });
      await rawPrisma.productCategory.deleteMany({ where: { companyId } });
      await rawPrisma.idempotencyRecord.deleteMany({ where: { companyId } });
      await rawPrisma.account.deleteMany({ where: { companyId } });
      await rawPrisma.companyMembership.deleteMany({ where: { companyId } });
      await rawPrisma.company.deleteMany({ where: { id: companyId } });
      await rawPrisma.user.deleteMany({ where: { id: userId } });
    }
    await app.close();
  });

  const runHex = (Date.now() & 0xffffffff).toString(16).padStart(8, '0');

  it('successfully processes 10 offline POS sales mutations in one sync batch with zero lag', async () => {
    const mutations = [];

    // Generate 10 offline sales (each purchasing 2 units = 20 units total)
    for (let i = 1; i <= 10; i++) {
      mutations.push({
        id: `${runHex}-0000-4000-8000-${i.toString().padStart(12, '0')}`,
        entityType: 'SALE',
        action: 'CREATE',
        entityId: `sale-offline-${runHex}-${i}`,
        payload: {
          items: [{ productId: testProductId, quantity: 2 }],
          payments: [{ method: 'CASH', amount: 11.0 }], // 2 units * 5.000 + 10% VAT = 11.000 BHD
        },
        clientTimestamp: new Date().toISOString(),
      });
    }

    const pushRes = await app.inject({
      method: 'POST',
      url: '/api/v1/sync/push',
      headers: { authorization: `Bearer ${authToken}` },
      payload: {
        deviceId: 'terminal-laptop-r1',
        registerNumber: 'R1',
        mutations,
      },
    });

    expect(pushRes.statusCode).toBe(200);
    const pushJson = pushRes.json();
    expect(pushJson.success).toBe(true);
    expect(pushJson.processedCount).toBe(10);
    expect(pushJson.failedCount).toBe(0);

    // Verify product stock decremented accurately: 500 - (10 sales * 2 units) = 480
    const updatedProd = await rawPrisma.product.findUnique({ where: { id: testProductId } });
    expect(Number(updatedProd?.stockQuantity)).toBe(480);

    // Verify 10 sales created
    const salesCount = await rawPrisma.sale.count({ where: { companyId } });
    expect(salesCount).toBe(10);
  });

  it('guarantees idempotency when identical sync batch is pushed again after network retry', async () => {
    const mutations = [];
    for (let i = 1; i <= 10; i++) {
      mutations.push({
        id: `${runHex}-0000-4000-8000-${i.toString().padStart(12, '0')}`,
        entityType: 'SALE',
        action: 'CREATE',
        entityId: `sale-offline-${runHex}-${i}`,
        payload: {
          items: [{ productId: testProductId, quantity: 2 }],
          payments: [{ method: 'CASH', amount: 11.0 }],
        },
        clientTimestamp: new Date().toISOString(),
      });
    }

    // Push identical batch again
    const retryRes = await app.inject({
      method: 'POST',
      url: '/api/v1/sync/push',
      headers: { authorization: `Bearer ${authToken}` },
      payload: {
        deviceId: 'terminal-laptop-r1',
        registerNumber: 'R1',
        mutations,
      },
    });

    expect(retryRes.statusCode).toBe(200);
    const retryJson = retryRes.json();
    expect(retryJson.processedCount).toBe(10);

    // Verify stock was NOT double-decremented (remains 480)
    const prodAfterRetry = await rawPrisma.product.findUnique({ where: { id: testProductId } });
    expect(Number(prodAfterRetry?.stockQuantity)).toBe(480);

    // Verify no duplicate sales were created
    const salesCountAfterRetry = await rawPrisma.sale.count({ where: { companyId } });
    expect(salesCountAfterRetry).toBe(10);
  });

  it('pulls all synced sales, products, and categories back to client via GET /api/v1/sync/pull', async () => {
    const pullRes = await app.inject({
      method: 'GET',
      url: '/api/v1/sync/pull',
      headers: { authorization: `Bearer ${authToken}` },
    });

    expect(pullRes.statusCode).toBe(200);
    const pullJson = pullRes.json();
    expect(pullJson.products.length).toBeGreaterThanOrEqual(1);
    expect(pullJson.sales.length).toBe(10);
    expect(pullJson.serverTime).toBeDefined();
  });
});
