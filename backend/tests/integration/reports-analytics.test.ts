import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe.sequential('Phase 7: Financial Reports & Owner Dashboard Analytics Integration Tests', () => {
  let app: FastifyInstance;
  let ownerToken: string;
  let cashierToken: string;
  let companyId = '';
  let ownerUserId = '';
  let cashierUserId = '';

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    app = await buildApp();
    await app.ready();

    // 1. Register isolated tenant Owner
    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Apex Reports Analytics Test WLL',
        ownerFullName: 'Reports Test Owner',
        ownerEmail: `rep.owner.${Date.now()}@apex-test.bh`,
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
      payload: { email: `rep.cashier.${Date.now()}@apex-test.bh`, roleId: cashierRole.id },
    });
    const cashierRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: invRes.json().token,
        fullName: 'Reports Test Cashier',
        password: 'Apex2026Secure!',
      },
    });
    const cashierBody = cashierRes.json();
    cashierToken = cashierBody.token;
    cashierUserId = cashierBody.user.id;

    // 3. Seed one product + POS sale + operating rent JE for report totals
    const prodRes = await app.inject({
      method: 'POST',
      url: '/api/v1/inventory/stock-log',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        mode: 'NEW_PRODUCT',
        name: 'Reports Roast Pack',
        sku: 'PR-901',
        purchaseCost: 2.0,
        sellingPrice: 10.0,
        initialStock: 10,
        paymentMethod: 'CASH',
      },
    });
    const prodId = prodRes.json().product.id as string;

    await app.inject({
      method: 'POST',
      url: '/api/v1/pos/checkout',
      headers: { authorization: `Bearer ${cashierToken}` },
      payload: {
        items: [{ productId: prodId, quantity: 2 }],
        payments: [{ method: 'CASH', amount: 22.0 }],
      },
    });

    await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/journals/manual',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: {
        description: 'Monthly office rent allocation',
        lines: [
          { accountCode: '6010', debit: 150.0, credit: 0, description: 'Office rent' },
          { accountCode: '1010', debit: 0, credit: 150.0, description: 'Payment via cash' },
        ],
      },
    });
  });

  afterAll(async () => {
    if (companyId) {
      await rawPrisma.auditLog.deleteMany({ where: { companyId } });
      await rawPrisma.stockMovement.deleteMany({ where: { companyId } });
      await rawPrisma.invoice.deleteMany({ where: { companyId } });
      await rawPrisma.sale.deleteMany({ where: { companyId } });
      await rawPrisma.journalEntry.deleteMany({ where: { companyId } });
      await rawPrisma.company.deleteMany({ where: { id: companyId } });
    }
    const uids = [ownerUserId, cashierUserId].filter(Boolean);
    if (uids.length > 0) {
      await rawPrisma.user.deleteMany({ where: { id: { in: uids } } });
    }
    await app.close();
  });

  // TEST 1: Trial Balance
  it('Generates Trial Balance and proves Debits == Credits', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/trial-balance',
      headers: { authorization: `Bearer ${ownerToken}` },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.report).toBeDefined();
    expect(body.report.isBalanced).toBe(true);
    expect(body.report.totalDebits).toBeGreaterThan(0);
    expect(body.report.totalDebits).toBe(body.report.totalCredits);
    expect(Array.isArray(body.report.accounts)).toBe(true);

    // Verify key accounts present
    const cashAcc = body.report.accounts.find((a: any) => a.code === '1010');
    expect(cashAcc).toBeDefined();
    expect(cashAcc.category).toBe('ASSET');
  });

  // TEST 2: General Ledger
  it('Generates General Ledger for Cash on Hand (1010) with running balances', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/general-ledger?accountCode=1010',
      headers: { authorization: `Bearer ${ownerToken}` },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.report).toBeDefined();
    expect(body.report.account.code).toBe('1010');
    expect(body.report.movements.length).toBeGreaterThan(0);

    // Check that rent expense credit is present in movements
    const rentMovement = body.report.movements.find((m: any) => m.credit === 150.0);
    expect(rentMovement).toBeDefined();
    expect(rentMovement.description).toBe('Payment via cash');
  });

  // TEST 3: Profit & Loss Statement (P&L)
  it('Generates Profit & Loss Statement verifying Gross Profit and Net Profit', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/profit-and-loss',
      headers: { authorization: `Bearer ${ownerToken}` },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    const pnl = body.report;
    expect(pnl).toBeDefined();

    expect(pnl.revenue).toBeDefined();
    expect(pnl.costOfGoodsSold).toBeDefined();
    expect(pnl.operatingExpenses).toBeDefined();

    // Verify Gross Profit formula: Revenue - COGS
    const expectedGrossProfit = Number((pnl.revenue.total - pnl.costOfGoodsSold.total).toFixed(3));
    expect(pnl.grossProfit).toBe(expectedGrossProfit);

    // Verify Net Profit formula: Gross Profit - Operating Expenses
    const expectedNetProfit = Number((pnl.grossProfit - pnl.operatingExpenses.total).toFixed(3));
    expect(pnl.netProfit).toBe(expectedNetProfit);

    // Verify Rent Expense is itemized
    const rentItem = pnl.operatingExpenses.accounts.find((a: any) => a.code === '6010');
    expect(rentItem).toBeDefined();
    expect(rentItem.amount).toBeGreaterThanOrEqual(150.0);
  });

  // TEST 4: Balance Sheet
  it('Generates Balance Sheet and proves Assets == Liabilities + Equity', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/balance-sheet',
      headers: { authorization: `Bearer ${ownerToken}` },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    const bs = body.report;
    expect(bs).toBeDefined();
    expect(bs.isBalanced).toBe(true);

    // Assert fundamental accounting equation
    expect(bs.assets.total).toBe(bs.totalLiabilitiesAndEquity);
    expect(bs.totalLiabilitiesAndEquity).toBe(
      Number((bs.liabilities.total + bs.equity.total).toFixed(3))
    );
  });

  // TEST 5: Owner Executive Dashboard Analytics
  it('Returns high-speed consolidated Owner Dashboard KPIs', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/analytics/owner-dashboard?timeframe=all_time',
      headers: { authorization: `Bearer ${ownerToken}` },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    const dash = body.dashboard;
    expect(dash).toBeDefined();

    // Financial Overview matches P&L
    expect(dash.financialSummary).toBeDefined();
    expect(typeof dash.financialSummary.grossRevenue).toBe('number');
    expect(typeof dash.financialSummary.netProfit).toBe('number');

    // Liquidity
    expect(dash.liquidity).toBeDefined();
    expect(typeof dash.liquidity.cashOnHand).toBe('number');
    expect(typeof dash.liquidity.bankBalance).toBe('number');
    expect(dash.liquidity.totalCashLiquidity).toBe(
      Number((dash.liquidity.cashOnHand + dash.liquidity.bankBalance + dash.liquidity.pettyCash).toFixed(3))
    );

    // Sales Metrics
    expect(dash.salesMetrics).toBeDefined();
    expect(dash.salesMetrics.salesCount).toBeGreaterThan(0);
    expect(dash.salesMetrics.paymentBreakdown.CASH).toBeDefined();

    // Inventory Health
    expect(dash.inventoryAlerts).toBeDefined();
    expect(typeof dash.inventoryAlerts.lowStockItemsCount).toBe('number');
  });

  // TEST 6: Dashboard Timeframe Filtering
  it('Supports timeframe query parameters (today, this_week, this_month)', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/analytics/owner-dashboard?timeframe=today',
      headers: { authorization: `Bearer ${ownerToken}` },
    });

    expect(res.statusCode).toBe(200);
    expect(res.json().dashboard.timeframe).toBe('today');
  });

  // TEST 7: RBAC Access Control
  it('Rejects users without accounting.reports.view permission', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/trial-balance',
      headers: { authorization: `Bearer ${cashierToken}` }, // Cashier role lacks accounting reports
    });

    expect(res.statusCode).toBe(403);
    expect(res.json().code).toBe('FORBIDDEN');
  });
});
