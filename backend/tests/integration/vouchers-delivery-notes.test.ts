import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe.sequential('Phase 4: Receipt/Payment Vouchers & Price-Redacted Delivery Notes E2E', () => {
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
  let invoiceAId = '';
  let billAId = '';

  // Tenant B (Cross-tenant adversary)
  let ownerTokenB = '';
  let companyBId = '';
  let ownerBUserId = '';

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    app = await buildApp();
    await app.ready();

    const regA = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Apex Phase4 Logistics WLL',
        ownerFullName: 'Owner A',
        ownerEmail: `p4.ownerA.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const bodyA = regA.json();
    ownerTokenA = bodyA.token;
    companyAId = bodyA.company.id;
    ownerAUserId = bodyA.user.id;

    // Cashier lacks invoicing.edit and purchases.*
    const cashierRole = await rawPrisma.role.findFirstOrThrow({
      where: { companyId: companyAId, name: 'Cashier' },
    });
    const invRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { email: `p4.cashier.${Date.now()}@apex-test.bh`, roleId: cashierRole.id },
    });
    const accRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: invRes.json().token,
        fullName: 'Cashier A',
        password: 'Apex2026Secure!',
      },
    });
    cashierTokenA = accRes.json().token;
    cashierAUserId = accRes.json().user.id;

    const regB = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Tenant B Adversary Logistics WLL',
        ownerFullName: 'Owner B',
        ownerEmail: `p4.ownerB.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const bodyB = regB.json();
    ownerTokenB = bodyB.token;
    companyBId = bodyB.company.id;
    ownerBUserId = bodyB.user.id;

    const product = await rawPrisma.product.create({
      data: {
        companyId: companyAId,
        name: 'Lenovo ThinkPad T14 Gen 5',
        sku: `P4-TP-${Date.now()}`,
        purchaseCost: 220.0,
        sellingPrice: 360.0,
        stockQuantity: 12,
        taxRate: 0.1,
      },
    });
    productAId = product.id;

    const custRes = await app.inject({
      method: 'POST',
      url: '/api/v1/customers',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        name: 'Bahrain National Bank HQ',
        category: 'CORPORATE',
        address: 'Bldg 44, Diplomatic Area, Manama',
      },
    });
    customerAId = custRes.json().customer.id;

    const supplier = await rawPrisma.supplier.create({
      data: { companyId: companyAId, name: 'Seef Computer Importers WLL' },
    });
    supplierAId = supplier.id;

    // Issue invoice: 2 * 360 = 720.000 + 72.000 VAT = 792.000 BHD
    const invoiceRes = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        customerId: customerAId,
        dueDate: new Date(Date.now() + 30 * 86400000).toISOString(),
        lines: [
          {
            productId: productAId,
            description: 'Lenovo ThinkPad T14 Gen 5',
            specifications: 'Core Ultra 7 / 32GB / 1TB NVMe / 3-Yr Onsite',
            quantity: 2,
            unitPrice: 360.0,
            taxRate: 0.1,
          },
        ],
      },
    });
    invoiceAId = invoiceRes.json().invoice.id;

    // Create unpaid purchase bill: 1 * 220 = 220 + 22 VAT = 242.000 BHD
    const billRes = await app.inject({
      method: 'POST',
      url: '/api/v1/purchases',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        supplierId: supplierAId,
        paymentSource: 'CREDIT',
        items: [
          { productId: productAId, description: 'ThinkPad T14 Stock', quantity: 1, unitCost: 220.0, taxRate: 0.1 },
        ],
      },
    });
    billAId = billRes.json().bill.id;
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

  it('Issues Delivery Note from Invoice with strict zero-price redaction and enforces dispatch state machine', async () => {
    const jeBefore = await rawPrisma.journalEntry.count({ where: { companyId: companyAId } });

    const dnRes = await app.inject({
      method: 'POST',
      url: '/api/v1/delivery-notes',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        invoiceId: invoiceAId,
        driverName: 'Hassan Ali',
        vehicleNumber: 'BH-48210',
        notes: 'Deliver to Gate 2 Security',
      },
    });
    expect(dnRes.statusCode).toBe(201);
    const dn = dnRes.json().deliveryNote;
    expect(dn.dnNumber).toMatch(/^DN-\d{4}-\d{4}$/);
    expect(dn.status).toBe('PENDING');
    expect(dn.shippingAddress).toContain('Diplomatic Area');
    expect(dn.items.length).toBe(1);
    expect(dn.items[0].specifications).toContain('Core Ultra 7');
    expect(Number(dn.items[0].orderedQty)).toBe(2);
    expect(Number(dn.items[0].dispatchedQty)).toBe(2);

    // STRIDE Information Disclosure Check: strictly NO unitPrice, purchaseCost, total, taxAmount, or margin fields!
    const serialized = JSON.stringify(dn);
    expect(serialized).not.toContain('"unitPrice"');
    expect(serialized).not.toContain('"purchaseCost"');
    expect(serialized).not.toContain('"taxAmount"');
    expect(serialized).not.toContain('"taxTotal"');
    expect(serialized).not.toContain('"total"');
    expect(dn.invoice).not.toHaveProperty('total');
    expect(dn.items[0]).not.toHaveProperty('unitPrice');

    // Non-posting guarantee: ZERO Journal Entries added
    const jeAfter = await rawPrisma.journalEntry.count({ where: { companyId: companyAId } });
    expect(jeAfter).toBe(jeBefore);

    // State transition: PENDING -> DISPATCHED -> DELIVERED, then locked against modification
    const dispRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/delivery-notes/${dn.id}/status`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { status: 'DISPATCHED' },
    });
    expect(dispRes.statusCode).toBe(200);
    expect(dispRes.json().deliveryNote.status).toBe('DISPATCHED');

    const delivRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/delivery-notes/${dn.id}/status`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { status: 'DELIVERED', receivedByName: 'Khalid Al-Mansoor' },
    });
    expect(delivRes.statusCode).toBe(200);
    expect(delivRes.json().deliveryNote.status).toBe('DELIVERED');
    expect(delivRes.json().deliveryNote.receivedByName).toBe('Khalid Al-Mansoor');

    const blockedMut = await app.inject({
      method: 'PATCH',
      url: `/api/v1/delivery-notes/${dn.id}/status`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { status: 'CANCELLED' },
    });
    expect(blockedMut.statusCode).toBe(400);
  });

  it('Enforces RBAC & Multi-Tenant IDOR isolation on Vouchers & Delivery Notes', async () => {
    const cashierRv = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/receipt',
      headers: { authorization: `Bearer ${cashierTokenA}` },
      payload: { invoiceId: invoiceAId, paymentMethod: 'CASH', amount: 100 },
    });
    expect(cashierRv.statusCode).toBe(403);

    const idorRv = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/receipt',
      headers: { authorization: `Bearer ${ownerTokenB}` },
      payload: { invoiceId: invoiceAId, paymentMethod: 'BANK', amount: 100 },
    });
    expect(idorRv.statusCode).toBe(404);

    const idorDn = await app.inject({
      method: 'POST',
      url: '/api/v1/delivery-notes',
      headers: { authorization: `Bearer ${ownerTokenB}` },
      payload: { invoiceId: invoiceAId },
    });
    expect(idorDn.statusCode).toBe(404);
  });

  it('Issues & Voids Receipt Voucher (RV-*) & Payment Voucher (PV-*), updating Invoice/Bill balances and balancing GL', async () => {
    // 1. Over-collection check: Invoice total is 792.000
    const overRv = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/receipt',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { invoiceId: invoiceAId, paymentMethod: 'BANK', amount: 800.0 },
    });
    expect(overRv.statusCode).toBe(400);

    // 2. Partial Receipt Voucher (Split 100 Cash + 292 Bank = 392.000) -> Invoice becomes PARTIALLY_PAID
    const rvRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/receipt',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        invoiceId: invoiceAId,
        paymentMethod: 'SPLIT',
        cashAmount: 100.0,
        bankAmount: 292.0,
        amount: 392.0,
        reference: 'CHQ-99104',
      },
    });
    expect(rvRes.statusCode).toBe(201);
    const rv = rvRes.json().receiptVoucher;
    expect(rv.voucherNumber).toMatch(/^RV-\d{4}-\d{4}$/);
    expect(rv.status).toBe('POSTED');
    expect(rv.invoice.status).toBe('PARTIALLY_PAID');

    // 3. Payment Voucher discharging Purchase Bill (242.000 via BANK) -> Bill becomes PAID
    const pvRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/payment',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        billId: billAId,
        paymentMethod: 'BANK',
        amount: 242.0,
        reference: 'WIRE-5510',
      },
    });
    expect(pvRes.statusCode).toBe(201);
    const pv = pvRes.json().paymentVoucher;
    expect(pv.voucherNumber).toMatch(/^PV-\d{4}-\d{4}$/);
    expect(pv.status).toBe('POSTED');
    expect(pv.bill.status).toBe('PAID');

    // 4. Void Receipt Voucher -> Compensating GL reversal posted & Invoice restored to ISSUED (0 paid)
    const voidRv = await app.inject({
      method: 'POST',
      url: `/api/v1/vouchers/receipt/${rv.id}/void`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { reason: 'Cheque bounced' },
    });
    expect(voidRv.statusCode).toBe(200);
    expect(voidRv.json().receiptVoucher.status).toBe('VOID');

    const refreshedInv = await rawPrisma.invoice.findUniqueOrThrow({ where: { id: invoiceAId } });
    expect(Number(refreshedInv.amountPaid)).toBeCloseTo(0.0, 3);
    expect(refreshedInv.status).toBe('ISSUED');

    // 5. Final Trial Balance check across all Vouchers + Reversals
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
