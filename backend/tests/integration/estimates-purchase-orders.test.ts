import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe.sequential('Phase 3: Estimates & Purchase Orders E2E & Security Integration', () => {
  let app: FastifyInstance;

  // Tenant A
  let ownerTokenA = '';
  let cashierTokenA = '';
  let companyAId = '';
  let ownerAUserId = '';
  let cashierAUserId = '';
  let customerAId = '';
  let supplierAId = '';
  let productAId = '';

  // Tenant B (Cross-tenant isolation adversary)
  let ownerTokenB = '';
  let companyBId = '';
  let ownerBUserId = '';

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    app = await buildApp();
    await app.ready();

    // 1. Register Tenant A
    const regA = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Apex Phase3 Commercial WLL',
        ownerFullName: 'Owner A',
        ownerEmail: `p3.ownerA.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const bodyA = regA.json();
    ownerTokenA = bodyA.token;
    companyAId = bodyA.company.id;
    ownerAUserId = bodyA.user.id;

    // 2. Invite & Accept Cashier in Tenant A (has invoicing.view / invoicing.create, lacks invoicing.edit / purchases.*)
    const cashierEmail = `p3.cashier.${Date.now()}@apex-test.bh`;
    const cashierRole = await rawPrisma.role.findFirstOrThrow({
      where: { companyId: companyAId, name: 'Cashier' },
    });
    const inviteRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { email: cashierEmail, roleId: cashierRole.id },
    });
    const acceptRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: inviteRes.json().token,
        fullName: 'Cashier A',
        password: 'Apex2026Secure!',
      },
    });
    cashierTokenA = acceptRes.json().token;
    cashierAUserId = acceptRes.json().user.id;

    // 3. Register Tenant B
    const regB = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Adversary Tenant B WLL',
        ownerFullName: 'Owner B',
        ownerEmail: `p3.ownerB.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const bodyB = regB.json();
    ownerTokenB = bodyB.token;
    companyBId = bodyB.company.id;
    ownerBUserId = bodyB.user.id;

    // 4. Create Tenant A fixtures (Product qty=5 @ 100.000 cost, Customer, Supplier)
    const product = await rawPrisma.product.create({
      data: {
        companyId: companyAId,
        name: 'Dell Precision 5680',
        sku: `P3-DELL-${Date.now()}`,
        purchaseCost: 100.0,
        sellingPrice: 180.0,
        stockQuantity: 5,
        taxRate: 0.1,
      },
    });
    productAId = product.id;

    const custRes = await app.inject({
      method: 'POST',
      url: '/api/v1/customers',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { name: 'Manama Engineering Consultants WLL', category: 'CORPORATE' },
    });
    customerAId = custRes.json().customer.id;

    const supplier = await rawPrisma.supplier.create({
      data: { companyId: companyAId, name: 'Bahrain Tech Wholesale Co.' },
    });
    supplierAId = supplier.id;
  });

  afterAll(async () => {
    try {
      await rawPrisma.company.deleteMany({ where: { id: { in: [companyAId, companyBId] } } });
      await rawPrisma.user.deleteMany({ where: { id: { in: [ownerAUserId, cashierAUserId, ownerBUserId] } } });
    } catch {
      // ignore teardown order errors
    }
    await app.close();
  });

  it('Enforces non-posting invariant: drafting Estimate & Purchase Order generates zero Journal Entries or Stock changes', async () => {
    const jeBefore = await rawPrisma.journalEntry.count({ where: { companyId: companyAId } });

    const estRes = await app.inject({
      method: 'POST',
      url: '/api/v1/estimates',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        customerId: customerAId,
        subject: 'Q4 Engineering Workstations',
        expiryDate: new Date(Date.now() + 30 * 86400000).toISOString(),
        templateFamily: 'CLASSIC_EXEC',
        status: 'DRAFT',
        items: [
          {
            productId: productAId,
            description: 'Dell Precision 5680',
            specifications: 'i9 / 32GB / RTX 3500 Ada',
            quantity: 2,
            unitPrice: 180.0,
            discountAmount: 10.0,
            taxRate: 0.1,
          },
        ],
      },
    });
    expect(estRes.statusCode).toBe(201);
    const est = estRes.json().estimate;
    expect(est.estimateNumber).toMatch(/^EST-\d{4}-\d{4}$/);
    expect(Number(est.subtotal)).toBeCloseTo(350.0, 3); // 2 * 180 - 10
    expect(Number(est.taxAmount)).toBeCloseTo(35.0, 3);
    expect(Number(est.totalAmount)).toBeCloseTo(385.0, 3);

    const poRes = await app.inject({
      method: 'POST',
      url: '/api/v1/purchase-orders',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        supplierId: supplierAId,
        expectedDate: new Date(Date.now() + 7 * 86400000).toISOString(),
        status: 'ISSUED',
        items: [
          {
            productId: productAId,
            description: 'Dell Precision 5680 Restock',
            quantity: 5,
            unitCost: 120.0,
            taxRate: 0.1,
          },
        ],
      },
    });
    expect(poRes.statusCode).toBe(201);
    const po = poRes.json().purchaseOrder;
    expect(po.poNumber).toMatch(/^PO-\d{4}-\d{4}$/);
    expect(Number(po.subtotal)).toBeCloseTo(600.0, 3);
    expect(Number(po.taxAmount)).toBeCloseTo(60.0, 3);
    expect(Number(po.totalAmount)).toBeCloseTo(660.0, 3);

    // Zero journal entries & product stock still unchanged at 5
    const jeAfter = await rawPrisma.journalEntry.count({ where: { companyId: companyAId } });
    expect(jeAfter).toBe(jeBefore);
    const prod = await rawPrisma.product.findUniqueOrThrow({ where: { id: productAId } });
    expect(Number(prod.stockQuantity)).toBe(5);
  });

  it('Enforces RBAC & Cross-Tenant Isolation across Estimates & Purchase Orders', async () => {
    const listEstA = await app.inject({
      method: 'GET',
      url: '/api/v1/estimates',
      headers: { authorization: `Bearer ${ownerTokenA}` },
    });
    const estAId = listEstA.json().estimates[0].id;

    const listPoA = await app.inject({
      method: 'GET',
      url: '/api/v1/purchase-orders',
      headers: { authorization: `Bearer ${ownerTokenA}` },
    });
    const poAId = listPoA.json().purchaseOrders[0].id;

    // 1. Cashier cannot convert Estimate (requires invoicing.edit) or create/convert PO (requires purchases.*)
    const cashierConvertEst = await app.inject({
      method: 'POST',
      url: `/api/v1/estimates/${estAId}/convert`,
      headers: { authorization: `Bearer ${cashierTokenA}` },
      payload: {},
    });
    expect(cashierConvertEst.statusCode).toBe(403);

    const cashierCreatePo = await app.inject({
      method: 'POST',
      url: '/api/v1/purchase-orders',
      headers: { authorization: `Bearer ${cashierTokenA}` },
      payload: {
        supplierId: supplierAId,
        items: [{ description: 'Unauthorized', quantity: 1, unitCost: 10 }],
      },
    });
    expect(cashierCreatePo.statusCode).toBe(403);

    // 2. Tenant B cannot view or convert Tenant A's Estimate or PO (IDOR block -> 404)
    const idorEst = await app.inject({
      method: 'GET',
      url: `/api/v1/estimates/${estAId}`,
      headers: { authorization: `Bearer ${ownerTokenB}` },
    });
    expect(idorEst.statusCode).toBe(404);

    const idorPo = await app.inject({
      method: 'POST',
      url: `/api/v1/purchase-orders/${poAId}/convert`,
      headers: { authorization: `Bearer ${ownerTokenB}` },
      payload: {},
    });
    expect(idorPo.statusCode).toBe(404);

    // 3. Tenant B cannot reference Tenant A's supplierId in its own PO
    const fkAttackPo = await app.inject({
      method: 'POST',
      url: '/api/v1/purchase-orders',
      headers: { authorization: `Bearer ${ownerTokenB}` },
      payload: {
        supplierId: supplierAId,
        items: [{ description: 'Cross-tenant FK', quantity: 1, unitCost: 10 }],
      },
    });
    expect(fkAttackPo.statusCode).toBe(404);
  });

  it('1-Click converts Estimate -> Tax Invoice, posts balanced GL, and locks Estimate against edits/double conversion', async () => {
    const listEstA = await app.inject({
      method: 'GET',
      url: '/api/v1/estimates',
      headers: { authorization: `Bearer ${ownerTokenA}` },
    });
    const est = listEstA.json().estimates[0];

    // Update status DRAFT -> SENT -> ACCEPTED
    const sentRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/estimates/${est.id}/status`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { status: 'SENT' },
    });
    expect(sentRes.statusCode).toBe(200);
    expect(sentRes.json().estimate.status).toBe('SENT');

    // Convert to Tax Invoice
    const convRes = await app.inject({
      method: 'POST',
      url: `/api/v1/estimates/${est.id}/convert`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { paymentTerms: 'Net 15' },
    });
    expect(convRes.statusCode).toBe(201);
    const { estimate: convertedEst, invoice } = convRes.json();

    expect(convertedEst.status).toBe('CONVERTED');
    expect(convertedEst.convertedInvoiceId).toBe(invoice.id);
    expect(invoice.invoiceNumber).toMatch(/^INV-\d{4}-\d{4}$/);
    expect(Number(invoice.subtotal)).toBeCloseTo(350.0, 3);
    expect(Number(invoice.taxTotal)).toBeCloseTo(35.0, 3);
    expect(Number(invoice.total)).toBeCloseTo(385.0, 3);

    // Converting again must fail cleanly (400)
    const doubleConv = await app.inject({
      method: 'POST',
      url: `/api/v1/estimates/${est.id}/convert`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {},
    });
    expect(doubleConv.statusCode).toBe(400);

    // Editing converted estimate must fail (400)
    const editConv = await app.inject({
      method: 'PATCH',
      url: `/api/v1/estimates/${est.id}`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { subject: 'Tampered post-conversion' },
    });
    expect(editConv.statusCode).toBe(400);
  });

  it('1-Click converts Purchase Order -> Purchase Bill, updates Inventory AVCO stock, and balances Trial Balance', async () => {
    const listPoA = await app.inject({
      method: 'GET',
      url: '/api/v1/purchase-orders',
      headers: { authorization: `Bearer ${ownerTokenA}` },
    });
    const po = listPoA.json().purchaseOrders[0];

    const convPoRes = await app.inject({
      method: 'POST',
      url: `/api/v1/purchase-orders/${po.id}/convert`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { paymentSource: 'CREDIT', updateStock: true },
    });
    expect(convPoRes.statusCode).toBe(201);
    const { purchaseOrder: billedPo, bill } = convPoRes.json();

    expect(billedPo.status).toBe('BILLED');
    expect(billedPo.convertedBillId).toBe(bill.id);
    expect(bill.billNumber).toMatch(/^BILL-\d{4}-\d{4}$/);
    expect(Number(bill.subtotal)).toBeCloseTo(600.0, 3);
    expect(Number(bill.taxAmount)).toBeCloseTo(60.0, 3);
    expect(Number(bill.totalAmount)).toBeCloseTo(660.0, 3);

    // Stock increased from 5 -> 10, AVCO updated cleanly from (5*100 + 5*120)/10 = 110.000 BHD
    const prod = await rawPrisma.product.findUniqueOrThrow({ where: { id: productAId } });
    expect(Number(prod.stockQuantity)).toBe(10);
    expect(Number(prod.purchaseCost)).toBeCloseTo(110.0, 3);

    // Double conversion blocked
    const secondConv = await app.inject({
      method: 'POST',
      url: `/api/v1/purchase-orders/${po.id}/convert`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {},
    });
    expect(secondConv.statusCode).toBe(400);

    // Final Trial Balance check across all converted documents
    const tbRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/trial-balance',
      headers: { authorization: `Bearer ${ownerTokenA}` },
    });
    expect(tbRes.statusCode).toBe(200);
    const tb = tbRes.json().report;
    expect(tb.isBalanced).toBe(true);
    expect(tb.totalDebits).toBe(tb.totalCredits);
  });
});
