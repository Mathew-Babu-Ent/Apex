import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('Phase 5: Inventory Engine & AVCO Valuation Integration Tests', () => {
  let app: FastifyInstance;
  let ownerToken: string;
  let cashierToken: string;
  let companyId: string;
  let testProductId: string;

  beforeAll(async () => {
    app = await buildApp();
    await app.ready();

    // Login Owner
    const loginRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: {
        email: 'owner@apex.bh',
        password: 'Apex2026Secure!',
      },
    });
    const loginBody = loginRes.json();
    ownerToken = loginBody.token;
    companyId = loginBody.company.id;
    const userId = loginBody.user.id;

    // Login Cashier
    const cashierRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: {
        email: 'cashier@apex.bh',
        password: 'Apex2026Secure!',
      },
    });
    cashierToken = cashierRes.json().token;

    // Setup dedicated test product in DB for subsequent tests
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
    const sku = `OATMILK-${Date.now()}`;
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
});
