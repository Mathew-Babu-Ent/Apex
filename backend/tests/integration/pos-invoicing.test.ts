import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import crypto from 'node:crypto';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe.sequential('Phase 6: POS Engine, Shifts & Invoicing Integration Tests', () => {
  let app: FastifyInstance;
  let ownerToken: string;
  let cashierToken: string;
  let companyId = '';
  let ownerUserId = '';
  let cashierId = '';
  let testProductId: string;
  let testProductInitialStock = 25;
  let sessionId: string;
  let createdCustomerId: string;
  let createdInvoiceId: string;

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    app = await buildApp();
    await app.ready();

    // 1. Register isolated tenant Owner
    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Apex POS Invoicing Test WLL',
        ownerFullName: 'POS Test Owner',
        ownerEmail: `pos.owner.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const ownerBody = regRes.json();
    ownerToken = ownerBody.token;
    companyId = ownerBody.company.id;
    ownerUserId = ownerBody.user.id;

    // 2. Invite & accept Cashier
    const cashierRole = await rawPrisma.role.findFirstOrThrow({
      where: { companyId, name: 'Cashier' },
    });
    const invRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: { email: `pos.cashier.${Date.now()}@apex-test.bh`, roleId: cashierRole.id },
    });
    const cashierRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: invRes.json().token,
        fullName: 'POS Test Cashier',
        password: 'Apex2026Secure!',
      },
    });
    const cashierBody = cashierRes.json();
    cashierToken = cashierBody.token;
    cashierId = cashierBody.user.id;

    // 3. Create dedicated test product
    const product = await rawPrisma.product.create({
      data: {
        companyId,
        name: `POS Test Item ${Date.now()}`,
        sku: `POS-ITEM-${Date.now()}`,
        barcode: `908400${Date.now().toString().slice(-7)}`,
        purchaseCost: 4.0, // 4.000 BHD COGS
        sellingPrice: 10.0, // 10.000 BHD selling price
        stockQuantity: testProductInitialStock,
        reorderThreshold: 5,
        taxRate: 0.1, // 10% Bahrain VAT
        isActive: true,
      },
    });
    testProductId = product.id;
  });

  afterAll(async () => {
    if (companyId) {
      await rawPrisma.auditLog.deleteMany({ where: { companyId } });
      await rawPrisma.stockMovement.deleteMany({ where: { companyId } });
      await rawPrisma.invoice.deleteMany({ where: { companyId } });
      await rawPrisma.sale.deleteMany({ where: { companyId } });
      await rawPrisma.posSession.deleteMany({ where: { companyId } });
      await rawPrisma.journalEntry.deleteMany({ where: { companyId } });
      await rawPrisma.company.deleteMany({ where: { id: companyId } });
    }
    const uids = [ownerUserId, cashierId].filter(Boolean);
    if (uids.length > 0) {
      await rawPrisma.user.deleteMany({ where: { id: { in: uids } } });
    }
    await app.close();
  });

  // TEST 1: Open Register Session
  it('Cashier opens a new POS shift session with opening float', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/sessions/open',
      headers: { authorization: `Bearer ${cashierToken}` },
      payload: {
        openingFloat: 50.0, // 50 BHD cash float
      },
    });

    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.session).toBeDefined();
    expect(body.session.status).toBe('OPEN');
    expect(Number(body.session.openingFloat)).toBe(50.0);
    sessionId = body.session.id;

    // Re-opening while session active returns the same session (idempotent)
    const idempotentRes = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/sessions/open',
      headers: { authorization: `Bearer ${cashierToken}` },
      payload: { openingFloat: 100.0 },
    });
    expect(idempotentRes.statusCode).toBe(201);
    expect(idempotentRes.json().session.id).toBe(sessionId);
  });

  // TEST 2: POS Checkout with Split Payments & Ledger Posting
  it('Cashier performs atomic checkout with split payments (Cash + BenefitPay)', async () => {
    // 2 items @ 10.000 BHD + 10% VAT (1.000 ea) = 22.000 BHD total
    // Split payments: 12.000 BHD Cash + 10.000 BHD BenefitPay (CARD)
    const idempotencyKey = crypto.randomUUID();

    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/checkout',
      headers: {
        authorization: `Bearer ${cashierToken}`,
        'idempotency-key': idempotencyKey,
      },
      payload: {
        sessionId,
        items: [{ productId: testProductId, quantity: 2, discount: 0 }],
        payments: [
          { method: 'CASH', amount: 12.0 },
          { method: 'CARD', amount: 10.0, reference: 'BENEFIT-REF-9921' },
        ],
        discountTotal: 0,
      },
    });

    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.saleId).toBeDefined();
    expect(body.receiptNumber).toMatch(/^REC-2026-\d{4}$/);
    expect(body.journalEntryNumber).toMatch(/^JE-2026-\d{4}$/);
    expect(Number(body.subtotal)).toBe(20.0);
    expect(Number(body.taxTotal)).toBe(2.0);
    expect(Number(body.total)).toBe(22.0);
    expect(body.status).toBe('COMPLETED');

    // Verify product stock was decremented from 25 to 23
    const updatedProd = await rawPrisma.product.findUnique({ where: { id: testProductId } });
    expect(Number(updatedProd?.stockQuantity)).toBe(testProductInitialStock - 2);

    // Verify stock movement was recorded
    const movement = await rawPrisma.stockMovement.findFirst({
      where: { referenceId: body.saleId, movementType: 'POS_SALE' },
    });
    expect(movement).toBeDefined();
    expect(Number(movement?.quantity)).toBe(-2);
    expect(Number(movement?.costPerUnit)).toBe(4.0);

    // Verify Outbox Event created for receipt printing/audit
    const outbox = await rawPrisma.outboxEvent.findFirst({
      where: { eventType: 'POS_RECEIPT_GENERATED', companyId },
      orderBy: { createdAt: 'desc' },
    });
    expect(outbox).toBeDefined();
    expect((outbox?.payload as any)?.receiptNumber).toBe(body.receiptNumber);
  });

  // TEST 3: Checkout Idempotency Verification
  it('Repeated checkout with identical Idempotency-Key returns cached sale without duplicate stock deduction', async () => {
    const idempotencyKey = crypto.randomUUID();

    // First call
    const firstRes = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/checkout',
      headers: {
        authorization: `Bearer ${cashierToken}`,
        'idempotency-key': idempotencyKey,
      },
      payload: {
        sessionId,
        items: [{ productId: testProductId, quantity: 1 }],
        payments: [{ method: 'CASH', amount: 11.0 }],
      },
    });
    expect(firstRes.statusCode).toBe(201);
    const saleId = firstRes.json().saleId;

    // Second call with same idempotency key
    const secondRes = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/checkout',
      headers: {
        authorization: `Bearer ${cashierToken}`,
        'idempotency-key': idempotencyKey,
      },
      payload: {
        sessionId,
        items: [{ productId: testProductId, quantity: 1 }],
        payments: [{ method: 'CASH', amount: 11.0 }],
      },
    });
    expect(secondRes.statusCode).toBe(201);
    expect(secondRes.json().saleId).toBe(saleId);

    // Stock should have decremented only by 1 (from 23 to 22)
    const product = await rawPrisma.product.findUnique({ where: { id: testProductId } });
    expect(Number(product?.stockQuantity)).toBe(22);
  });

  // TEST 4: Overselling Prevention
  it('Rejects checkout if quantity exceeds available stock', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/checkout',
      headers: { authorization: `Bearer ${cashierToken}` },
      payload: {
        sessionId,
        items: [{ productId: testProductId, quantity: 9999 }], // Exceeds stock of 22
        payments: [{ method: 'CASH', amount: 109989.0 }],
      },
    });

    expect(res.statusCode).toBe(400);
    const body = res.json();
    expect(body.code).toBe('BAD_REQUEST');
    expect(body.message).toContain('Insufficient stock');
  });

  // TEST 5: Payment Mismatch Validation
  it('Rejects checkout when payment amount does not match grand total', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/checkout',
      headers: { authorization: `Bearer ${cashierToken}` },
      payload: {
        sessionId,
        items: [{ productId: testProductId, quantity: 1 }],
        payments: [{ method: 'CASH', amount: 5.0 }], // Required: 11.000 BHD
      },
    });

    expect(res.statusCode).toBe(400);
    const body = res.json();
    expect(body.message).toContain('Payment amount mismatch');
  });

  // TEST 6: Customer Registration
  it('Cashier registers a corporate customer with CR and VAT numbers', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/customers',
      headers: { authorization: `Bearer ${cashierToken}` },
      payload: {
        name: 'Bahrain Petrochemical Supply W.L.L.',
        email: 'procurement@bps-bahrain.com',
        phone: '+973 17889900',
        crNumber: '44556-3',
        vatNumber: '200044556300002',
        address: 'Sitra Industrial Area, Block 601, Bahrain',
      },
    });

    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.customer).toBeDefined();
    expect(body.customer.name).toBe('Bahrain Petrochemical Supply W.L.L.');
    expect(body.customer.crNumber).toBe('44556-3');
    createdCustomerId = body.customer.id;

    // Search customer
    const searchRes = await app.inject({
      method: 'GET',
      url: '/api/v1/customers?search=Petrochemical',
      headers: { authorization: `Bearer ${cashierToken}` },
    });
    expect(searchRes.statusCode).toBe(200);
    expect(searchRes.json().customers.length).toBeGreaterThanOrEqual(1);
  });

  // TEST 7: Issue NBR-Compliant B2B Tax Invoice & Post to Accounts Receivable
  it('Owner issues a commercial tax invoice with automatic Accounts Receivable ledger posting', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        customerId: createdCustomerId,
        dueDate: '2026-12-15',
        notes: 'Monthly enterprise supply agreement. Due within 30 days.',
        lines: [
          {
            productId: testProductId,
            description: 'Enterprise Bulk Item Supply',
            quantity: 5,
            unitPrice: 20.0, // 5 * 20 = 100.000 BHD + 10% VAT = 110.000 BHD
            taxRate: 0.1,
          },
        ],
      },
    });

    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.invoice).toBeDefined();
    expect(body.invoice.invoiceNumber).toMatch(/^INV-2026-\d{4}$/);
    expect(body.invoice.journalEntryNumber).toMatch(/^JE-2026-\d{4}$/);
    expect(Number(body.invoice.subtotal)).toBe(100.0);
    expect(Number(body.invoice.taxTotal)).toBe(10.0);
    expect(Number(body.invoice.total)).toBe(110.0);
    expect(body.invoice.status).toBe('ISSUED');
    createdInvoiceId = body.invoice.id;

    // Verify journal entry in DB: Debit AR (1200) 110, Credit Sales (4010) 100, Credit VAT (2100) 10
    const journal = await rawPrisma.journalEntry.findFirst({
      where: { referenceId: createdInvoiceId, referenceType: 'SALE_CREDIT' },
      include: { lines: { include: { account: true } } },
    });
    expect(journal).toBeDefined();
    const totalDebit = journal?.lines.reduce((sum, l) => sum + Number(l.debit), 0);
    const totalCredit = journal?.lines.reduce((sum, l) => sum + Number(l.credit), 0);
    expect(totalDebit).toBe(110.0);
    expect(totalCredit).toBe(110.0);

    const debitLine = journal?.lines.find((l) => l.account.code === '1200');
    const salesLine = journal?.lines.find((l) => l.account.code === '4010');
    const vatLine = journal?.lines.find((l) => l.account.code === '2100');

    expect(Number(debitLine?.debit)).toBe(110.0);
    expect(Number(salesLine?.credit)).toBe(100.0);
    expect(Number(vatLine?.credit)).toBe(10.0);
  });

  // TEST 8: Invoice Details & Payment Status Update
  it('Retrieves invoice details and records payment', async () => {
    // 1. Get Invoice details
    const getRes = await app.inject({
      method: 'GET',
      url: `/api/v1/invoices/${createdInvoiceId}`,
      headers: { authorization: `Bearer ${ownerToken}` },
    });
    expect(getRes.statusCode).toBe(200);
    const getBody = getRes.json();
    expect(getBody.invoice.balanceDue).toBe(110.0);
    expect(getBody.invoice.isFullyPaid).toBe(false);

    // 2. Partial Payment (50.000 BHD)
    const partialRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/invoices/${createdInvoiceId}/status`,
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        status: 'PARTIALLY_PAID',
        amountPaid: 50.0,
      },
    });
    expect(partialRes.statusCode).toBe(200);
    expect(partialRes.json().invoice.status).toBe('PARTIALLY_PAID');
    expect(Number(partialRes.json().invoice.amountPaid)).toBe(50.0);

    // 3. Full Settlement (110.000 BHD)
    const fullRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/invoices/${createdInvoiceId}/status`,
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        status: 'PAID',
        amountPaid: 110.0,
      },
    });
    expect(fullRes.statusCode).toBe(200);
    expect(fullRes.json().invoice.status).toBe('PAID');
    expect(Number(fullRes.json().invoice.amountPaid)).toBe(110.0);
  });

  // TEST 9: Close POS Session & Drawer Reconciliation
  it('Cashier closes shift session and drawer cash is reconciled', async () => {
    // Opening float = 50.000 BHD
    // Cash from Test 2 = 12.000 BHD
    // Cash from Test 3 = 11.000 BHD
    // Total expected cash = 50 + 12 + 11 = 73.000 BHD
    const closeRes = await app.inject({
      method: 'POST',
      url: `/api/v1/pos/sessions/${sessionId}/close`,
      headers: { authorization: `Bearer ${cashierToken}` },
      payload: {
        closingCash: 73.0, // Counted drawer exactly matches expected
      },
    });

    expect(closeRes.statusCode).toBe(200);
    const body = closeRes.json();
    expect(body.status).toBe('CLOSED');
    expect(body.openingFloat).toBe(50.0);
    expect(body.cashSalesTotal).toBe(23.0);
    expect(body.expectedCash).toBe(73.0);
    expect(body.closingCountedCash).toBe(73.0);
    expect(body.discrepancy).toBe(0.0);
    expect(body.isBalanced).toBe(true);
  });

  // TEST 10: Security and Access Control
  it('Rejects unauthorized requests without valid JWT', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/checkout',
      payload: {
        sessionId,
        items: [{ productId: testProductId, quantity: 1 }],
        payments: [{ method: 'CASH', amount: 11.0 }],
      },
    });
    expect(res.statusCode).toBe(401);
  });

  // TEST 11: Optional Due Date + Revert Paid Invoice Back to Unpaid + Edit Reopened Invoice
  it('Supports optional dueDate, reverting paid invoice to unpaid, and full editing afterwards', async () => {
    // 1. Create invoice with dueDate omitted (optional due date)
    const createRes = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        subject: 'Custom Event Catering',
        lines: [{ description: 'Catering Tray', quantity: 2, unitPrice: 25.0, taxRate: 0.1 }],
      },
    });
    expect(createRes.statusCode).toBe(201);
    const inv = createRes.json().invoice;
    expect(inv.paymentTerms).toBe('NO_DUE_DATE');

    // 2. Pay invoice in full via CASH
    const payRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/invoices/${inv.id}/status`,
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: { status: 'PAID', amountPaid: 55.0, paymentMethod: 'CASH' },
    });
    expect(payRes.statusCode).toBe(200);
    expect(payRes.json().invoice.status).toBe('PAID');

    // 3. Revert paid invoice back to unpaid
    const revertRes = await app.inject({
      method: 'POST',
      url: `/api/v1/invoices/${inv.id}/revert-payment`,
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: { reason: 'Customer transfer bounced' },
    });
    expect(revertRes.statusCode).toBe(200);
    const reverted = revertRes.json().invoice;
    expect(reverted.status).toBe('ISSUED');
    expect(Number(reverted.amountPaid)).toBe(0);
    expect(reverted.paymentReversalJournalNumber).toBeTruthy();

    // 4. Re-reverting an already-unpaid invoice returns 400
    const secondRevert = await app.inject({
      method: 'POST',
      url: `/api/v1/invoices/${inv.id}/revert-payment`,
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {},
    });
    expect(secondRevert.statusCode).toBe(400);

    // 5. Edit all fields + lines on the reopened invoice
    const editRes = await app.inject({
      method: 'PUT',
      url: `/api/v1/invoices/${inv.id}`,
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        subject: 'Updated Event Catering',
        orderNumber: 'PO-REV-001',
        dueDate: null,
        notes: 'Updated notes\nWire Details: Bank: NBB • IBAN: BH67NBOB00000012345678',
        lines: [{ description: 'Deluxe Catering Tray', quantity: 3, unitPrice: 30.0, taxRate: 0.1 }],
      },
    });
    expect(editRes.statusCode).toBe(200);
    const edited = editRes.json().invoice;
    expect(edited.subject).toBe('Updated Event Catering');
    expect(edited.orderNumber).toBe('PO-REV-001');
    expect(edited.paymentTerms).toBe('NO_DUE_DATE');
    expect(Number(edited.total)).toBe(99.0);
  });
});
