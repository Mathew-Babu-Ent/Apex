import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import crypto from 'node:crypto';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';
import { OutboxWorker } from '../../src/core/outbox/outbox.worker.js';
import { AuditService } from '../../src/modules/audit/audit.service.js';

describe.sequential('Phase 8: End-to-End MVP System Verification Workflow', () => {
  let app: FastifyInstance;
  let ownerToken: string;
  let cashierToken: string;
  let companyId: string;
  let ownerUserId: string;
  let cashierUserId: string;
  let testProductId: string;
  let posSessionId: string;
  let corporateCustomerId: string;
  let testInvoiceId: string;

  beforeAll(async () => {
    app = await buildApp();
    await app.ready();
  });

  afterAll(async () => {
    await app.close();
  });

  // STEP 1: Multi-Tenancy Onboarding - Register New Company
  it('Step 1: Successfully registers a new company and owner with automated Chart of Accounts', async () => {
    const uniqueEmail = `owner.e2e.${Date.now()}@saargrocers.bh`;

    const registerRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Saar Specialty Grocers W.L.L.',
        legalName: 'Saar Specialty Trading W.L.L.',
        crNumber: `109283-${Date.now().toString().slice(-4)}`,
        vatNumber: '200088991100002',
        ownerEmail: uniqueEmail,
        ownerPassword: 'Apex2026Secure!',
        ownerFullName: 'Zainab Al-Majid',
      },
    });

    expect(registerRes.statusCode).toBe(201);
    const body = registerRes.json();
    expect(body.company).toBeDefined();
    expect(body.token).toBeDefined();

    companyId = body.company.id;
    ownerUserId = body.user.id;
    ownerToken = body.token;

    // Verify 20 Bahrain accounts were auto-seeded for this brand-new company
    const accountsCount = await rawPrisma.account.count({ where: { companyId } });
    expect(accountsCount).toBeGreaterThanOrEqual(18);

    // Verify Owner role was assigned
    const roles = await rawPrisma.role.findMany({ where: { companyId } });
    expect(roles.some((r) => r.name === 'Owner')).toBe(true);
    expect(roles.some((r) => r.name === 'Cashier')).toBe(true);
  });

  // STEP 2: Staff Invitation & RBAC - Invite Cashier & Accept Invite
  it('Step 2: Owner invites a frontline cashier who accepts token and logs in', async () => {
    const cashierEmail = `cashier.e2e.${Date.now()}@saargrocers.bh`;

    // 0. Fetch the Cashier role ID created during company registration
    const cashierRole = await rawPrisma.role.findFirst({
      where: { companyId, name: 'Cashier' },
    });
    expect(cashierRole).toBeDefined();

    // 1. Owner generates single-use invitation
    const inviteRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        email: cashierEmail,
        roleId: cashierRole!.id,
      },
    });

    expect(inviteRes.statusCode).toBe(201);
    const inviteToken = inviteRes.json().token;

    // 2. Cashier accepts invitation and sets password
    const acceptRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: inviteToken,
        fullName: 'Ali Salman',
        password: 'CashierPassword2026!',
      },
    });

    expect(acceptRes.statusCode).toBe(201);
    const acceptBody = acceptRes.json();
    cashierToken = acceptBody.token;
    cashierUserId = acceptBody.user.id;

    // 3. Verify Cashier cannot manage accounts (RBAC test)
    const unauthorizedRes = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${cashierToken}` },
      payload: {
        code: '9999',
        name: 'Unauthorized Account',
        category: 'ASSET',
        normalBalance: 'DEBIT',
      },
    });
    expect(unauthorizedRes.statusCode).toBe(403);
  });

  // STEP 3: Catalog & Barcode - Create Product and Lookup via Barcode Scanner
  it('Step 3: Creates product catalog item and tests instant POS barcode scanner lookup', async () => {
    const testBarcode = `608400${Date.now().toString().slice(-7)}`;

    const createProductRes = await app.inject({
      method: 'POST',
      url: '/api/v1/products',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        name: 'Royal Organic Cardamom 100g',
        sku: `PR-${Date.now().toString().slice(-6)}`,
        barcode: testBarcode,
        purchaseCost: 2.0, // 2.000 BHD cost
        sellingPrice: 5.0, // 5.000 BHD retail
        initialStock: 40, // 40 units starting stock
        reorderThreshold: 10,
        taxRate: 0.1, // 10% Bahrain VAT
      },
    });

    expect(createProductRes.statusCode).toBe(201);
    testProductId = createProductRes.json().product.id;

    // Instant Barcode lookup (POS Scanner emulation)
    const barcodeRes = await app.inject({
      method: 'GET',
      url: `/api/v1/products/barcode/${testBarcode}`,
      headers: { authorization: `Bearer ${cashierToken}` },
    });

    expect(barcodeRes.statusCode).toBe(200);
    expect(barcodeRes.json().product.id).toBe(testProductId);
    expect(Number(barcodeRes.json().product.stockQuantity)).toBe(40);
  });

  // STEP 4: Shift Management - Cashier Opens Shift Session
  it('Step 4: Cashier opens register shift session with 30.000 BHD cash float', async () => {
    const sessionRes = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/sessions/open',
      headers: { authorization: `Bearer ${cashierToken}` },
      payload: {
        openingFloat: 30.0,
      },
    });

    expect(sessionRes.statusCode).toBe(201);
    const body = sessionRes.json();
    expect(body.session.status).toBe('OPEN');
    expect(Number(body.session.openingFloat)).toBe(30.0);
    posSessionId = body.session.id;
  });

  // STEP 5: Atomic POS Checkout - Split Payments, Stock Decrement & Ledger Posting
  it('Step 5: Performs atomic checkout for 4 units with split payment and idempotency', async () => {
    // 4 units @ 5.000 BHD = 20.000 BHD net + 2.000 BHD VAT = 22.000 BHD gross
    // Split payment: 10.000 BHD Cash + 12.000 BHD BenefitPay (CARD)
    const idempotencyKey = crypto.randomUUID();

    const checkoutRes = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/checkout',
      headers: {
        authorization: `Bearer ${cashierToken}`,
        'idempotency-key': idempotencyKey,
      },
      payload: {
        sessionId: posSessionId,
        items: [{ productId: testProductId, quantity: 4 }],
        payments: [
          { method: 'CASH', amount: 10.0 },
          { method: 'CARD', amount: 12.0, reference: 'BENEFIT-REF-7711' },
        ],
      },
    });

    expect(checkoutRes.statusCode).toBe(201);
    const sale = checkoutRes.json();
    expect(sale.receiptNumber).toMatch(/^REC-2026-\d{4}$/);
    expect(sale.journalEntryNumber).toMatch(/^JE-2026-\d{4}$/);
    expect(Number(sale.subtotal)).toBe(20.0);
    expect(Number(sale.taxTotal)).toBe(2.0);
    expect(Number(sale.total)).toBe(22.0);

    // Verify inventory reduced by 4 units (from 40 to 36)
    const product = await rawPrisma.product.findUnique({ where: { id: testProductId } });
    expect(Number(product?.stockQuantity)).toBe(36);

    // Verify idempotency: re-executing returns cached result without decrementing stock again
    const repeatRes = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/checkout',
      headers: {
        authorization: `Bearer ${cashierToken}`,
        'idempotency-key': idempotencyKey,
      },
      payload: {
        sessionId: posSessionId,
        items: [{ productId: testProductId, quantity: 4 }],
        payments: [
          { method: 'CASH', amount: 10.0 },
          { method: 'CARD', amount: 12.0 },
        ],
      },
    });
    expect(repeatRes.statusCode).toBe(201);
    const prodAfterRepeat = await rawPrisma.product.findUnique({ where: { id: testProductId } });
    expect(Number(prodAfterRepeat?.stockQuantity)).toBe(36);
  });

  // STEP 6: Commercial Tax Invoicing - Issue B2B Invoice to Corporate Customer
  it('Step 6: Issues NBR-compliant tax invoice to corporate client with Accounts Receivable posting', async () => {
    // 1. Create customer
    const customerRes = await app.inject({
      method: 'POST',
      url: '/api/v1/customers',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        name: 'Bahrain Hospitality Group W.L.L.',
        email: 'accounts@bhg.bh',
        phone: '+973 17556677',
        crNumber: '99281-4',
        vatNumber: '200099281400002',
      },
    });
    expect(customerRes.statusCode).toBe(201);
    corporateCustomerId = customerRes.json().customer.id;

    // 2. Issue Invoice: 10 units @ 5.000 BHD = 50.000 BHD net + 5.000 BHD VAT = 55.000 BHD gross
    const invoiceRes = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        customerId: corporateCustomerId,
        dueDate: '2026-12-31',
        lines: [
          {
            productId: testProductId,
            description: 'Bulk Hospitality Supply - Cardamom',
            quantity: 10,
            unitPrice: 5.0,
            taxRate: 0.1,
          },
        ],
      },
    });

    expect(invoiceRes.statusCode).toBe(201);
    const invoice = invoiceRes.json().invoice;
    expect(invoice.invoiceNumber).toMatch(/^INV-2026-\d{4}$/);
    expect(Number(invoice.subtotal)).toBe(50.0);
    expect(Number(invoice.taxTotal)).toBe(5.0);
    expect(Number(invoice.total)).toBe(55.0);
    expect(invoice.status).toBe('ISSUED');
    testInvoiceId = invoice.id;
  });

  // STEP 7: Reliability - Outbox Worker & Audit Trail
  it('Step 7: Outbox worker processes pending background events and audit logs track operations', async () => {
    // 1. Record an audit log for price review
    await AuditService.recordLog({
      companyId,
      userId: ownerUserId,
      action: 'PRICE_REVIEWED',
      entityType: 'Product',
      entityId: testProductId,
      previousState: { sellingPrice: 5.0 },
      newState: { sellingPrice: 5.0, reviewed: true },
    });

    // 2. Query audit logs via API
    const auditRes = await app.inject({
      method: 'GET',
      url: '/api/v1/audit/logs',
      headers: { authorization: `Bearer ${ownerToken}` },
    });
    expect(auditRes.statusCode).toBe(200);
    expect(auditRes.json().logs.length).toBeGreaterThanOrEqual(1);

    // 3. Process Outbox events batch
    const outboxResult = await OutboxWorker.processPendingEventsBatch();
    expect(outboxResult.processed).toBeGreaterThanOrEqual(1);

    // Verify all pending events are now COMPLETED
    const remainingPending = await rawPrisma.outboxEvent.count({
      where: { companyId, status: 'PENDING' },
    });
    expect(remainingPending).toBe(0);
  });

  // STEP 8: Shift Close & Cash Drawer Reconciliation
  it('Step 8: Cashier closes register shift session and reconciles drawer cash', async () => {
    // Expected drawer cash: 30.000 BHD float + 10.000 BHD cash sale = 40.000 BHD
    const closeRes = await app.inject({
      method: 'POST',
      url: `/api/v1/pos/sessions/${posSessionId}/close`,
      headers: { authorization: `Bearer ${cashierToken}` },
      payload: {
        closingCash: 40.0,
      },
    });

    expect(closeRes.statusCode).toBe(200);
    const body = closeRes.json();
    expect(body.status).toBe('CLOSED');
    expect(body.openingFloat).toBe(30.0);
    expect(body.cashSalesTotal).toBe(10.0);
    expect(body.expectedCash).toBe(40.0);
    expect(body.closingCountedCash).toBe(40.0);
    expect(body.discrepancy).toBe(0.0);
    expect(body.isBalanced).toBe(true);
  });

  // STEP 9: Accounting Equilibrium & Executive Owner Dashboard Assertion
  it('Step 9: Validates Trial Balance, Balance Sheet, and Owner Dashboard KPIs', async () => {
    // 1. Trial Balance: Sum of Debits == Sum of Credits
    const tbRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/trial-balance',
      headers: { authorization: `Bearer ${ownerToken}` },
    });
    expect(tbRes.statusCode).toBe(200);
    expect(tbRes.json().report.isBalanced).toBe(true);
    expect(tbRes.json().report.totalDebits).toBe(tbRes.json().report.totalCredits);

    // 2. Profit & Loss: Revenue (20 POS + 50 Invoice = 70 BHD) - COGS (8 BHD) = Gross Profit (62 BHD)
    const pnlRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/profit-and-loss',
      headers: { authorization: `Bearer ${ownerToken}` },
    });
    expect(pnlRes.statusCode).toBe(200);
    const pnl = pnlRes.json().report;
    expect(pnl.revenue.total).toBe(70.0);
    expect(pnl.costOfGoodsSold.total).toBe(8.0);
    expect(pnl.grossProfit).toBe(62.0);
    expect(pnl.netProfit).toBe(62.0); // No operating expenses posted for this company

    // 3. Balance Sheet: Assets == Liabilities + Equity
    const bsRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/balance-sheet',
      headers: { authorization: `Bearer ${ownerToken}` },
    });
    expect(bsRes.statusCode).toBe(200);
    const bs = bsRes.json().report;
    expect(bs.isBalanced).toBe(true);
    expect(bs.assets.total).toBe(bs.totalLiabilitiesAndEquity);

    // 4. Owner Dashboard KPIs
    const dashRes = await app.inject({
      method: 'GET',
      url: '/api/v1/analytics/owner-dashboard?timeframe=all_time',
      headers: { authorization: `Bearer ${ownerToken}` },
    });
    expect(dashRes.statusCode).toBe(200);
    const dash = dashRes.json().dashboard;

    expect(dash.financialSummary.grossRevenue).toBe(70.0);
    expect(dash.financialSummary.costOfGoodsSold).toBe(8.0);
    expect(dash.financialSummary.netProfit).toBe(62.0);
    // Step 3 initial stock purchase (40 * 2.000 = 80.000 BHD Cash out) + Step 5 POS Cash sale (10.000 BHD Cash in) = -70.000 BHD
    expect(dash.liquidity.cashOnHand).toBe(-70.0);
    expect(dash.liquidity.bankBalance).toBe(12.0);
    expect(dash.liquidity.totalCashLiquidity).toBe(-58.0);
    expect(dash.liquidity.accountsReceivable).toBe(55.0); // From unpaid invoice
    expect(dash.salesMetrics.salesCount).toBe(1);
    expect(dash.topSellingProducts.length).toBeGreaterThanOrEqual(1);
    // 4 units sold via POS in Step 5 + 10 units sold via Commercial Invoice in Step 6 = 14 total units
    expect(dash.topSellingProducts[0].quantitySold).toBe(14);
  });
});
