import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('Phase 5: Inventory Engine & AVCO Valuation Integration Tests', () => {
  let app: FastifyInstance;
  let ownerToken: string;
  let cashierToken: string;
  let companyId = '';
  let userId = '';
  let cashierUserId = '';
  let testProductId: string;

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    app = await buildApp();
    await app.ready();

    // Register isolated tenant Owner & Cashier
    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Apex Inventory Engine Test WLL',
        ownerFullName: 'Inv Test Owner',
        ownerEmail: `inv.owner.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const loginBody = regRes.json();
    ownerToken = loginBody.token;
    companyId = loginBody.company.id;
    userId = loginBody.user.id;

    const cashierRole = await rawPrisma.role.findFirstOrThrow({
      where: { companyId, name: 'Cashier' },
    });
    const invRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: { email: `inv.cashier.${Date.now()}@apex-test.bh`, roleId: cashierRole.id },
    });
    const cashierRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: invRes.json().token,
        fullName: 'Inv Test Cashier',
        password: 'Apex2026Secure!',
      },
    });
    cashierToken = cashierRes.json().token;
    cashierUserId = cashierRes.json().user.id;

    // Seed baseline products inside this isolated tenant for catalog/barcode assertions
    await rawPrisma.product.createMany({
      data: [
        {
          companyId,
          name: 'Specialty Espresso Beans 1kg',
          sku: 'ESP-1KG',
          barcode: '6084001234567',
          purchaseCost: 4.5,
          sellingPrice: 9.0,
          stockQuantity: 50,
          reorderThreshold: 10,
          taxRate: 0.1,
        },
        {
          companyId,
          name: 'Single Origin V60 500g',
          sku: 'PR-002',
          barcode: '6084001234568',
          purchaseCost: 3.0,
          sellingPrice: 6.5,
          stockQuantity: 20,
          reorderThreshold: 5,
          taxRate: 0.1,
        },
        {
          companyId,
          name: 'Ceramic Pour Over Dripper',
          sku: 'PR-003',
          barcode: '6084001234569',
          purchaseCost: 5.0,
          sellingPrice: 12.0,
          stockQuantity: 15,
          reorderThreshold: 3,
          taxRate: 0.1,
        },
      ],
    });

    // Setup dedicated test product in DB for AVCO & damage tests
    const testSku = `MATCHA-TEST-${Date.now()}`;
    const product = await rawPrisma.product.create({
      data: {
        companyId,
        name: 'Ceremonial Matcha Powder 250g',
        sku: testSku,
        barcode: `608400${Date.now().toString().slice(-7)}`,
        purchaseCost: 3.0,
        sellingPrice: 7.5,
        stockQuantity: 10,
        reorderThreshold: 5,
        taxRate: 0.1,
      },
    });
    testProductId = product.id;

    await rawPrisma.stockMovement.create({
      data: {
        companyId,
        productId: product.id,
        movementType: 'PURCHASE_RECEIPT',
        quantity: 10,
        costPerUnit: 3.0,
        totalCost: 30.0,
        createdById: userId,
      },
    });
  });

  afterAll(async () => {
    if (companyId) {
      await rawPrisma.auditLog.deleteMany({ where: { companyId } });
      await rawPrisma.stockMovement.deleteMany({ where: { companyId } });
      await rawPrisma.journalEntry.deleteMany({ where: { companyId } });
      await rawPrisma.company.deleteMany({ where: { id: companyId } });
    }
    const uids = [userId, cashierUserId].filter(Boolean);
    if (uids.length > 0) {
      await rawPrisma.user.deleteMany({ where: { id: { in: uids } } });
    }
    await app.close();
    await rawPrisma.$disconnect();
  });

  it('1. GET /api/v1/products returns seeded products with stock valuation', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/products',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.products.length).toBeGreaterThanOrEqual(4);

    const espresso = body.products.find((p: { sku: string }) => p.sku === 'ESP-1KG');
    expect(espresso).toBeDefined();
    expect(espresso.name).toBe('Specialty Espresso Beans 1kg');
    expect(espresso.purchaseCost).toBe(4.5);
    expect(espresso.sellingPrice).toBe(9.0);
    expect(espresso.stockQuantity).toBe(50);
    expect(espresso.totalValuation).toBe(225.0); // 50 * 4.500 BHD
  });

  it('2. GET /api/v1/products/barcode/:code provides instant POS barcode scan lookup', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/products/barcode/6084001234567',
      headers: {
        authorization: `Bearer ${cashierToken}`,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.product.sku).toBe('ESP-1KG');
    expect(body.product.sellingPrice).toBe(9.0);
    expect(body.product.taxRate).toBe(0.1);
  });

  it('3. POST /api/v1/products creates a new product and initial stock movement', async () => {
    const sku = `PR-${Date.now().toString().slice(-6)}`;
    const barcode = `608400${Date.now().toString().slice(-7)}`;

    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/products',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
      payload: {
        name: 'Barista Oat Milk 1L',
        sku,
        barcode,
        purchaseCost: 0.9,
        sellingPrice: 1.9,
        initialStock: 24,
        reorderThreshold: 10,
        taxRate: 0.1,
      },
    });

    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.product.sku).toBe(sku);
    expect(Number(body.product.stockQuantity)).toBe(24);

    // Verify initial stock movement was recorded
    const movements = await rawPrisma.stockMovement.findMany({
      where: { productId: body.product.id },
    });
    expect(movements.length).toBe(1);
    expect(movements[0].movementType).toBe('PURCHASE_RECEIPT');
    expect(Number(movements[0].quantity)).toBe(24);
  });

  it('4. POST /api/v1/inventory/purchase-receipt calculates Moving Weighted Average Cost (AVCO) accurately', async () => {
    // Current state: 10 units @ 3.000 BHD (value = 30 BHD)
    // Receive 10 more units @ 4.000 BHD (value = 40 BHD)
    // New Total Quantity: 20 units
    // New AVCO: (30 + 40) / 20 = 70 / 20 = 3.500 BHD
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/inventory/purchase-receipt',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
      payload: {
        productId: testProductId,
        quantityReceived: 10,
        unitCost: 4.0, // 4.000 BHD
        referenceId: 'PO-2026-TEST',
      },
    });

    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.product.previousStock).toBe(10);
    expect(body.product.newStock).toBe(20);
    expect(body.product.newCostAVCO).toBe(3.5); // AVCO is mathematically 3.500 BHD!

    // Check movement record
    expect(body.movement.movementType).toBe('PURCHASE_RECEIPT');
    expect(Number(body.movement.costPerUnit)).toBe(4.0);
  });

  it('5. POST /api/v1/inventory/adjust handles damaged stock / waste adjustment', async () => {
    // Adjust stock from 20 down to 18 units due to damage
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/inventory/adjust',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
      payload: {
        productId: testProductId,
        newQuantity: 18,
        reason: 'DAMAGE_LOSS',
        note: 'Damaged during delivery unpacking',
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.previousStock).toBe(20);
    expect(body.newStock).toBe(18);
    expect(body.difference).toBe(-2);
    expect(body.movement.movementType).toBe('DAMAGE_LOSS');
  });

  it('6. GET /api/v1/inventory/low-stock alerts when product reaches or breaches threshold', async () => {
    // Set stock to 4 (threshold is 5)
    await rawPrisma.product.update({
      where: { id: testProductId },
      data: { stockQuantity: 4 },
    });

    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/inventory/low-stock',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    const alertItem = body.items.find((item: { id: string }) => item.id === testProductId);
    expect(alertItem).toBeDefined();
    expect(alertItem.currentStock).toBe(4);
    expect(alertItem.reorderThreshold).toBe(5);
  });

  it('7. GET /api/v1/inventory/movements returns complete historical audit trail', async () => {
    const res = await app.inject({
      method: 'GET',
      url: `/api/v1/inventory/movements?productId=${testProductId}`,
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    // Must contain initial stock, purchase receipt, and damage loss movements
    expect(body.movements.length).toBeGreaterThanOrEqual(3);
    const types = body.movements.map((m: { movementType: string }) => m.movementType);
    expect(types).toContain('PURCHASE_RECEIPT');
    expect(types).toContain('DAMAGE_LOSS');
  });

  it('8. POST /api/v1/inventory/stock-log enforces PR-XXX SKU format and posts balanced JournalEntry for split purchase', async () => {
    const badRes = await app.inject({
      method: 'POST',
      url: '/api/v1/inventory/stock-log',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        mode: 'NEW_PRODUCT',
        name: 'Invalid SKU Widget',
        sku: 'sdsdsd',
        purchaseCost: 2.0,
        sellingPrice: 4.0,
        initialStock: 5,
      },
    });
    expect(badRes.statusCode).toBe(400);

    const suffix = Date.now().toString().slice(-5);
    const sku = `PR-${suffix}`;
    const remindDate = new Date().toISOString().split('T')[0];

    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/inventory/stock-log',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        mode: 'NEW_PRODUCT',
        name: 'Unified Split Stock Item',
        sku,
        purchaseCost: 4.0,
        sellingPrice: 8.5,
        initialStock: 5, // Total = 20.000 BHD
        remindAt: remindDate,
        inlineSupplier: {
          name: `Al-Manama Wholesale ${suffix}`,
          phone: '+973 17000111',
        },
        paymentMethod: 'SPLIT',
        cashAmount: 8.0,
        bankAmount: 12.0,
        referenceId: `BILL-${suffix}`,
      },
    });

    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.product.sku).toBe(sku);
    expect(body.product.remindAt).toBe(remindDate);
    expect(body.product.isReminderDue).toBe(true);
    expect(body.movement.paymentMethod).toBe('SPLIT');
    expect(body.movement.journalEntryId).toBeTruthy();

    // Edit movement -> quantity 5 -> 6 @ 4.000 = 24.000 via BANK
    const editRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/inventory/movements/${body.movement.id}`,
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        quantity: 6,
        costPerUnit: 4.0,
        paymentMethod: 'BANK',
        reasonNote: 'Corrected bill count',
      },
    });
    expect(editRes.statusCode).toBe(200);
    expect(editRes.json().product.stockQuantity).toBe(6);
    expect(editRes.json().movement.totalCost).toBe(24);
    expect(editRes.json().movement.paymentMethod).toBe('BANK');

    // Delete movement -> restores stock to 0 and posts REVERSAL journal entry
    const delRes = await app.inject({
      method: 'DELETE',
      url: `/api/v1/inventory/movements/${body.movement.id}`,
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: { reason: 'Duplicate entry cleanup' },
    });
    expect(delRes.statusCode).toBe(200);
    expect(delRes.json().product.stockQuantity).toBe(0);
    expect(delRes.json().reversalEntryNumber).toBeTruthy();
  });
});
