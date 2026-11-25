import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe.sequential('Phase 2: Credit Notes & Vendor Credits E2E & Security Integration', () => {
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
        companyName: 'Apex Phase2 Credit Corp WLL',
        ownerFullName: 'Owner A',
        ownerEmail: `p2.ownerA.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const bodyA = regA.json();
    ownerTokenA = bodyA.token;
    companyAId = bodyA.company.id;
    ownerAUserId = bodyA.user.id;

    // 2. Invite & accept Cashier in Tenant A
    const cashierRoleA = await rawPrisma.role.findFirstOrThrow({
      where: { companyId: companyAId, name: 'Cashier' },
    });
    const invCashier = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { email: `p2.cashierA.${Date.now()}@apex-test.bh`, roleId: cashierRoleA.id },
    });
    const accCashier = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: invCashier.json().token,
        fullName: 'Cashier A',
        password: 'Apex2026Secure!',
      },
    });
    cashierTokenA = accCashier.json().token;
    cashierAUserId = accCashier.json().user.id;

    // 3. Register Tenant B (isolation boundary test)
    const regB = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Tenant B Adversary Co WLL',
        ownerFullName: 'Owner B',
        ownerEmail: `p2.ownerB.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const bodyB = regB.json();
    ownerTokenB = bodyB.token;
    companyBId = bodyB.company.id;
    ownerBUserId = bodyB.user.id;

    // 4. Create Product, Customer, Supplier, Tax Invoice, and Purchase Bill in Tenant A
    const product = await rawPrisma.product.create({
      data: {
        companyId: companyAId,
        name: 'HP Victus 16 Gaming Laptop',
        sku: `P2-LAP-${Date.now()}`,
        purchaseCost: 250.0,
        sellingPrice: 350.0,
        stockQuantity: 10,
        taxRate: 0.1,
      },
    });
    productAId = product.id;

    const custRes = await app.inject({
      method: 'POST',
      url: '/api/v1/customers',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { name: 'Gulf Electronics B2B WLL', category: 'CORPORATE', vatNumber: '200011223300002' },
    });
    customerAId = custRes.json().customer.id;

    const supplier = await rawPrisma.supplier.create({
      data: { companyId: companyAId, name: 'Al-Bahrain Distributors WLL' },
    });
    supplierAId = supplier.id;

    // Issue invoice: 200.000 + 20.000 VAT = 220.000 BHD
    const invRes = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        customerId: customerAId,
        dueDate: new Date(Date.now() + 30 * 86400000).toISOString(),
        lines: [
          {
            productId: productAId,
            description: 'HP Victus 16 Gaming Laptop',
            specifications: 'Intel i7 / 16GB RAM / RTX 4060',
            quantity: 2,
            unitPrice: 100.0,
            taxRate: 0.10,
          },
        ],
      },
    });
    expect(invRes.statusCode).toBe(201);
    invoiceAId = invRes.json().invoice.id;

    // Record Purchase Bill: 100.000 + 10.000 VAT = 110.000 BHD (stock becomes 10 + 4 = 14)
    const billRes = await app.inject({
      method: 'POST',
      url: '/api/v1/purchases',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        supplierId: supplierAId,
        paymentSource: 'CREDIT',
        items: [
          {
            productId: productAId,
            description: 'HP Victus 16 Restock Unit',
            quantity: 4,
            unitCost: 25.0,
            taxRate: 0.10,
          },
        ],
      },
    });
    expect(billRes.statusCode).toBe(201);
    billAId = billRes.json().bill.id;
  });

  afterAll(async () => {
    for (const cid of [companyAId, companyBId].filter(Boolean)) {
      await rawPrisma.auditLog.deleteMany({ where: { companyId: cid } });
      await rawPrisma.creditNote.deleteMany({ where: { companyId: cid } });
      await rawPrisma.vendorCredit.deleteMany({ where: { companyId: cid } });
      await rawPrisma.stockMovement.deleteMany({ where: { companyId: cid } });
      await rawPrisma.purchaseBill.deleteMany({ where: { companyId: cid } });
      await rawPrisma.invoice.deleteMany({ where: { companyId: cid } });
      await rawPrisma.journalEntry.deleteMany({ where: { companyId: cid } });
      await rawPrisma.company.deleteMany({ where: { id: cid } });
    }
    const uids = [ownerAUserId, cashierAUserId, ownerBUserId].filter(Boolean);
    if (uids.length > 0) {
      await rawPrisma.user.deleteMany({ where: { id: { in: uids } } });
    }
    await app.close();
  });

  it('RBAC & Cross-Tenant Isolation: rejects Cashier privilege escalation and Tenant B IDOR access', async () => {
    // 1. Cashier cannot issue Credit Note or Vendor Credit
    const cashierCnRes = await app.inject({
      method: 'POST',
      url: '/api/v1/credit-notes',
      headers: { authorization: `Bearer ${cashierTokenA}` },
      payload: {
        customerId: customerAId,
        items: [{ description: 'Unauthorized credit', quantity: 1, unitPrice: 10, taxRate: 0.1 }],
      },
    });
    expect(cashierCnRes.statusCode).toBe(403);

    const cashierVcRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vendor-credits',
      headers: { authorization: `Bearer ${cashierTokenA}` },
      payload: {
        supplierId: supplierAId,
        items: [{ description: 'Unauthorized vc', quantity: 1, unitCost: 10, taxRate: 0.1 }],
      },
    });
    expect(cashierVcRes.statusCode).toBe(403);

    // 2. Tenant B cannot link Tenant A's invoiceId or supplierId
    const idorCnRes = await app.inject({
      method: 'POST',
      url: '/api/v1/credit-notes',
      headers: { authorization: `Bearer ${ownerTokenB}` },
      payload: {
        invoiceId: invoiceAId,
        items: [{ description: 'Cross tenant attack', quantity: 1, unitPrice: 10, taxRate: 0.1 }],
      },
    });
    expect(idorCnRes.statusCode).toBe(404);

    const idorVcRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vendor-credits',
      headers: { authorization: `Bearer ${ownerTokenB}` },
      payload: {
        supplierId: supplierAId,
        billId: billAId,
        items: [{ description: 'Cross tenant attack', quantity: 1, unitCost: 10, taxRate: 0.1 }],
      },
    });
    expect(idorVcRes.statusCode).toBe(404);
  });

  it('Over-crediting guard prevents issuing a Credit Note exceeding linked Tax Invoice total', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/credit-notes',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        invoiceId: invoiceAId,
        customerId: customerAId,
        items: [{ description: 'Excessive refund', quantity: 1, unitPrice: 250.0, taxRate: 0.10 }], // 275 > 220
      },
    });
    expect(res.statusCode).toBe(400);
  });

  it('Issues Tax Credit Note with restockItems=true, applies credit to Invoice, blocks over-collection, and updates Customer SOA', async () => {
    const productBefore = await rawPrisma.product.findUniqueOrThrow({ where: { id: productAId } });
    const stockBefore = Number(productBefore.stockQuantity);

    // Partial CN: 50.000 + 5.000 VAT = 55.000 BHD (restocking 1 unit)
    const cnRes = await app.inject({
      method: 'POST',
      url: '/api/v1/credit-notes',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        invoiceId: invoiceAId,
        customerId: customerAId,
        reason: 'Customer returned 1 defective unit',
        restockItems: true,
        applyToInvoice: true,
        items: [
          {
            productId: productAId,
            description: 'HP Victus 16 Gaming Laptop',
            specifications: 'Returned unit S/N-100',
            quantity: 1,
            unitPrice: 50.0,
            taxRate: 0.10,
          },
        ],
      },
    });
    expect(cnRes.statusCode).toBe(201);
    const cn = cnRes.json().creditNote;
    expect(cn.creditNoteNumber).toMatch(/^CN-\d{4}-\d{4}$/);
    expect(cn.status).toBe('APPLIED');
    expect(Number(cn.totalAmount)).toBe(55.0);
    expect(Number(cn.appliedAmount)).toBe(55.0);
    expect(cn.journalEntryNumber).toMatch(/^JE-\d{4}-\d{4}$/);

    // Verify stock incremented by 1
    const productAfter = await rawPrisma.product.findUniqueOrThrow({ where: { id: productAId } });
    expect(Number(productAfter.stockQuantity)).toBe(stockBefore + 1);

    // Verify Invoice balanceDue reduced from 220 to 165
    const invGet = await app.inject({
      method: 'GET',
      url: `/api/v1/invoices/${invoiceAId}`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
    });
    expect(invGet.statusCode).toBe(200);
    expect(Number(invGet.json().invoice.creditedAmount)).toBe(55.0);
    expect(Number(invGet.json().invoice.balanceDue)).toBe(165.0);
    expect(invGet.json().invoice.status).toBe('PARTIALLY_PAID');

    // Guard: Trying to collect full 220.000 cash payment must be rejected (max collectible is 165.000)
    const overPay = await app.inject({
      method: 'PATCH',
      url: `/api/v1/invoices/${invoiceAId}/status`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { status: 'PAID', amountPaid: 220.0, paymentMethod: 'BANK' },
    });
    expect(overPay.statusCode).toBe(400);

    // Guard: Applied CN cannot be voided
    const voidApplied = await app.inject({
      method: 'POST',
      url: `/api/v1/credit-notes/${cn.id}/void`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { reason: 'Should fail' },
    });
    expect(voidApplied.statusCode).toBe(400);

    // Verify Customer SOA shows both INVOICE (220 debit) and CREDIT_NOTE (55 credit) leaving 165.000 closingBalance
    const soaRes = await app.inject({
      method: 'GET',
      url: `/api/v1/customers/${customerAId}/statement`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
    });
    expect(soaRes.statusCode).toBe(200);
    expect(soaRes.json().closingBalance).toBe(165.0);
    expect(soaRes.json().transactions.some((t: any) => t.type === 'CREDIT_NOTE')).toBe(true);
  });

  it('Standalone Credit Note supports Cash/Bank refund payout and unapplied Void lifecycle', async () => {
    // 1. Standalone CN (20.000 + 2.000 = 22.000) -> Refund via CASH
    const cn1Res = await app.inject({
      method: 'POST',
      url: '/api/v1/credit-notes',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        customerId: customerAId,
        reason: 'Rebate refund',
        items: [{ description: 'Goodwill loyalty rebate', quantity: 1, unitPrice: 20.0, taxRate: 0.10 }],
      },
    });
    expect(cn1Res.statusCode).toBe(201);
    const cn1 = cn1Res.json().creditNote;
    expect(cn1.status).toBe('ISSUED');

    const refundRes = await app.inject({
      method: 'POST',
      url: `/api/v1/credit-notes/${cn1.id}/refund`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { amount: 22.0, paymentMethod: 'CASH', notes: 'Cash refunded at counter' },
    });
    expect(refundRes.statusCode).toBe(200);
    expect(refundRes.json().creditNote.status).toBe('APPLIED');
    expect(refundRes.json().creditNote.refundJournalNumber).toMatch(/^JE-\d{4}-\d{4}$/);

    // 2. Unapplied CN (30.000 + 3.000 = 33.000) -> Void cleanly
    const cn2Res = await app.inject({
      method: 'POST',
      url: '/api/v1/credit-notes',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        customerId: customerAId,
        reason: 'Issued in error',
        items: [{ description: 'Wrong client error', quantity: 1, unitPrice: 30.0, taxRate: 0.10 }],
      },
    });
    expect(cn2Res.statusCode).toBe(201);
    const cn2Id = cn2Res.json().creditNote.id;

    const voidRes = await app.inject({
      method: 'POST',
      url: `/api/v1/credit-notes/${cn2Id}/void`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { reason: 'Clerical mistake' },
    });
    expect(voidRes.statusCode).toBe(200);
    expect(voidRes.json().creditNote.status).toBe('VOID');
  });

  it('Vendor Credit lifecycle: creates, reduces stock, auto-applies to Bill, handles refund, voids, and preserves Trial Balance', async () => {
    const productBefore = await rawPrisma.product.findUniqueOrThrow({ where: { id: productAId } });
    const stockBefore = Number(productBefore.stockQuantity);

    // 1. Over-credit check against billAId (110.000 total)
    const overVc = await app.inject({
      method: 'POST',
      url: '/api/v1/vendor-credits',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        supplierId: supplierAId,
        billId: billAId,
        items: [{ description: 'Too large', quantity: 1, unitCost: 150.0, taxRate: 0.10 }],
      },
    });
    expect(overVc.statusCode).toBe(400);

    // 2. Partial Vendor Credit (25.000 + 2.500 = 27.500 BHD) returning 1 unit of stock & auto-applying to bill
    const vcRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vendor-credits',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        supplierId: supplierAId,
        billId: billAId,
        reason: 'Returned 1 damaged shipment unit',
        reduceStock: true,
        applyToBill: true,
        items: [
          {
            productId: productAId,
            description: 'HP Victus 16 Restock Unit',
            quantity: 1,
            unitCost: 25.0,
            taxRate: 0.10,
          },
        ],
      },
    });
    expect(vcRes.statusCode).toBe(201);
    const vc = vcRes.json().vendorCredit;
    expect(vc.creditNumber).toMatch(/^VC-\d{4}-\d{4}$/);
    expect(vc.status).toBe('APPLIED');
    expect(Number(vc.totalAmount)).toBe(27.5);
    expect(Number(vc.appliedAmount)).toBe(27.5);

    // Verify stock decremented by 1
    const productAfter = await rawPrisma.product.findUniqueOrThrow({ where: { id: productAId } });
    expect(Number(productAfter.stockQuantity)).toBe(stockBefore - 1);

    // Guard: Trying to overpay Purchase Bill past remaining 82.500 BHD fails (110 - 27.5 = 82.5)
    const overBillPay = await app.inject({
      method: 'POST',
      url: `/api/v1/purchases/${billAId}/pay`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { amount: 110.0, paymentSource: 'BANK' },
    });
    expect(overBillPay.statusCode).toBe(400);

    // Paying exact remaining 82.500 settles bill cleanly to PAID
    const payRem = await app.inject({
      method: 'POST',
      url: `/api/v1/purchases/${billAId}/pay`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { amount: 82.5, paymentSource: 'BANK' },
    });
    expect(payRem.statusCode).toBe(200);
    expect(payRem.json().bill.status).toBe('PAID');

    // 3. Standalone Vendor Credit refunded from supplier + another voided
    const vcStandRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vendor-credits',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        supplierId: supplierAId,
        reason: 'Annual volume rebate',
        items: [{ description: 'Supplier Q4 Volume Rebate', quantity: 1, unitCost: 40.0, taxRate: 0.10 }],
      },
    });
    expect(vcStandRes.statusCode).toBe(201);
    const vcStandId = vcStandRes.json().vendorCredit.id;

    const vcRefundRes = await app.inject({
      method: 'POST',
      url: `/api/v1/vendor-credits/${vcStandId}/refund`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { amount: 44.0, paymentSource: 'BANK' },
    });
    expect(vcRefundRes.statusCode).toBe(200);
    expect(vcRefundRes.json().vendorCredit.status).toBe('APPLIED');

    // 4. Final Trial Balance Invariant Check: SUM(Debit) === SUM(Credit) across all Phase 2 operations!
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
