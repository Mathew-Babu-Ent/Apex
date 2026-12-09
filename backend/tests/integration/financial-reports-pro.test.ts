import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('Financial Reports Pro (P&L Accrual/Cash, TB As-Of/Range, BS Fiscal Year & Hierarchy)', () => {
  let app: FastifyInstance;
  let token = '';
  let companyId = '';
  let customerPartyId = '';
  let legacyCustomerId = '';

  beforeAll(async () => {
    app = await buildApp();
    await app.ready();

    const stamp = Date.now();
    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: `Apex Reports Pro ${stamp} WLL`,
        ownerFullName: 'Reports Owner',
        ownerEmail: `reports-pro-${stamp}@example.com`,
        ownerPassword: 'StrongPassword2026!',
      },
    });
    expect(regRes.statusCode).toBe(201);
    const body = regRes.json();
    token = body.token;
    companyId = body.company.id;

    // Configure non-January financial year: April 1
    const fyRes = await app.inject({
      method: 'PATCH',
      url: '/api/v1/auth/company',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        fiscalYearStartMonth: 4,
        fiscalYearStartDay: 1,
      },
    });
    expect(fyRes.statusCode).toBe(200);
    expect(fyRes.json().company.fiscalYearStartMonth).toBe(4);

    // Create a Customer Party for credit invoicing + receipt allocation
    const partyRes = await app.inject({
      method: 'POST',
      url: '/api/v1/parties',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        partyType: 'COMPANY',
        name: 'Al-Noor Retail W.L.L.',
        isCustomer: true,
        isSupplier: false,
      },
    });
    expect(partyRes.statusCode).toBe(201);
    customerPartyId = partyRes.json().party.id;
    legacyCustomerId = partyRes.json().party.customerId;
  }, 60_000);

  afterAll(async () => {
    await app.close();
    if (companyId) {
      await rawPrisma.receiptAllocation.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.receiptVoucher.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.invoiceLine.deleteMany({ where: { invoice: { companyId } } }).catch(() => {});
      await rawPrisma.invoice.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.expense.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.journalLine.deleteMany({ where: { journalEntry: { companyId } } }).catch(() => {});
      await rawPrisma.journalEntry.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.partyLedger.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.customerProfile.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.supplierProfile.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.party.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.customer.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.account.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.accountGroup.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.company.delete({ where: { id: companyId } }).catch(() => {});
    }
  }, 30_000);

  it('computes P&L Accrual vs Cash, Comparisons, TB As-Of/Range, BS Fiscal Year split & Historical cutoff', async () => {
    // 1. Prior Fiscal Year (2026-02-15, before April 1 2026):
    //    Cash Sale/Invoice 100.000 + 10% VAT = 110.000 (settled in Feb) + Cash Expense 20.000 -> Prior Net = 80.000
    const priorInvRes = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        customerId: legacyCustomerId,
        partyId: customerPartyId,
        issueDate: '2026-02-15',
        dueDate: '2026-03-15',
        lines: [{ description: 'Prior FY Consulting', quantity: 1, unitPrice: 100, taxRate: 0.1 }],
      },
    });
    expect(priorInvRes.statusCode).toBe(201);
    const priorInv = priorInvRes.json().invoice ?? priorInvRes.json();
    const priorInvId = priorInv.id as string;
    const upd1 = await rawPrisma.journalEntry.updateMany({
      where: {
        companyId,
        OR: [
          { referenceId: priorInvId },
          ...(priorInv.journalEntryNumber ? [{ entryNumber: priorInv.journalEntryNumber }] : []),
        ],
      },
      data: { transactionDate: new Date('2026-02-15T00:00:00.000Z') },
    });
    expect(upd1.count).toBeGreaterThan(0);

    const priorPayRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/receipt',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        customerId: legacyCustomerId,
        issueDate: '2026-02-20',
        paymentMethod: 'BANK',
        amount: 110,
        allocations: [{ invoiceId: priorInvId, amount: 110 }],
      },
    });
    expect(priorPayRes.statusCode).toBe(201);
    const priorPay = priorPayRes.json().receiptVoucher;
    expect(priorPay?.journalEntryId).toBeTruthy();
    const upd2 = await rawPrisma.journalEntry.updateMany({
      where: { companyId, id: priorPay.journalEntryId },
      data: { transactionDate: new Date('2026-02-20T00:00:00.000Z') },
    });
    expect(upd2.count).toBe(1);

    const expCatsRes = await app.inject({
      method: 'GET',
      url: '/api/v1/expenses/categories',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(expCatsRes.statusCode).toBe(200);
    const expenseCatId = expCatsRes.json().categories[0].id as string;

    const priorExpRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        categoryId: expenseCatId,
        description: 'Prior FY Utilities',
        amount: 20,
        expenseDate: '2026-02-18',
        paymentMethod: 'CASH',
      },
    });
    expect(priorExpRes.statusCode).toBe(201);
    const priorExp = priorExpRes.json().expense ?? priorExpRes.json();
    if (priorExp.journalEntryId) {
      await rawPrisma.journalEntry.updateMany({
        where: { companyId, id: priorExp.journalEntryId },
        data: { transactionDate: new Date('2026-02-18T00:00:00.000Z') },
      });
    }

    // 2. Current Fiscal Year (2026-10-10): Credit Invoice 200.000 + 10% VAT = 220.000
    const octInvRes = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        customerId: legacyCustomerId,
        partyId: customerPartyId,
        issueDate: '2026-10-10',
        dueDate: '2026-11-10',
        lines: [{ description: 'Oct Advisory', quantity: 1, unitPrice: 200, taxRate: 0.1 }],
      },
    });
    expect(octInvRes.statusCode).toBe(201);
    const octInv = octInvRes.json().invoice ?? octInvRes.json();
    const octInvId = octInv.id as string;
    const upd4 = await rawPrisma.journalEntry.updateMany({
      where: {
        companyId,
        OR: [
          { referenceId: octInvId },
          ...(octInv.journalEntryNumber ? [{ entryNumber: octInv.journalEntryNumber }] : []),
        ],
      },
      data: { transactionDate: new Date('2026-10-10T00:00:00.000Z') },
    });
    expect(upd4.count).toBeGreaterThan(0);

    // Partial Receipt (50% = 110.000) in November (2026-11-05)
    const novReceiptRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/receipt',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        customerId: legacyCustomerId,
        issueDate: '2026-11-05',
        paymentMethod: 'BANK',
        amount: 110,
        allocations: [{ invoiceId: octInvId, amount: 110 }],
      },
    });
    expect(novReceiptRes.statusCode).toBe(201);
    const novReceipt = novReceiptRes.json().receiptVoucher;
    expect(novReceipt?.journalEntryId).toBeTruthy();
    const upd5 = await rawPrisma.journalEntry.updateMany({
      where: { companyId, id: novReceipt.journalEntryId },
      data: { transactionDate: new Date('2026-11-05T00:00:00.000Z') },
    });
    expect(upd5.count).toBe(1);

    // 3. Post-cutoff December Expense (2026-12-20) — must be EXCLUDED from 2026-11-30 reports
    const decExpRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        categoryId: expenseCatId,
        description: 'Dec Future Expense',
        amount: 50,
        expenseDate: '2026-12-20',
        paymentMethod: 'CASH',
      },
    });
    expect(decExpRes.statusCode).toBe(201);
    const decExp = decExpRes.json().expense ?? decExpRes.json();
    if (decExp.journalEntryId) {
      await rawPrisma.journalEntry.updateMany({
        where: { companyId, id: decExp.journalEntryId },
        data: { transactionDate: new Date('2026-12-20T00:00:00.000Z') },
      });
    }

    // A. P&L Accrual (Oct 2026) -> 200.000 Revenue
    const plOctAccrual = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/profit-and-loss?startDate=2026-10-01&endDate=2026-10-31&basis=ACCRUAL',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(plOctAccrual.statusCode).toBe(200);
    const octAcc = plOctAccrual.json().report;
    expect(octAcc.revenue.total).toBe(200);
    expect(octAcc.netProfit).toBe(200);
    expect(Array.isArray(octAcc.hierarchy.income)).toBe(true);

    // B. P&L Cash (Oct 2026 vs Nov 2026) -> Oct Cash = 0, Nov Cash = 100 (50% of 200 ex-VAT)
    const plOctCash = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/profit-and-loss?startDate=2026-10-01&endDate=2026-10-31&basis=CASH',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(plOctCash.statusCode).toBe(200);
    expect(plOctCash.json().report.revenue.total).toBe(0);

    const plNovCash = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/profit-and-loss?startDate=2026-11-01&endDate=2026-11-30&basis=CASH&compareStartDate=2026-10-01&compareEndDate=2026-10-31',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(plNovCash.statusCode).toBe(200);
    const novCash = plNovCash.json().report;
    expect(novCash.revenue.total).toBe(100);
    expect(novCash.revenue.compareTotal).toBe(0);
    expect(novCash.revenue.difference).toBe(100);
    // Zero previous-period value must yield null changePct (no NaN/Infinity)
    expect(novCash.revenue.changePct).toBeNull();

    // C. Trial Balance As-Of 2026-11-30 -> balanced + AR subledger reconciled at 110.000
    const tbAsOf = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/trial-balance?mode=AS_OF&asOfDate=2026-11-30',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(tbAsOf.statusCode).toBe(200);
    const tb1 = tbAsOf.json().report;
    expect(tb1.isBalanced).toBe(true);
    expect(tb1.totalDebits).toBe(tb1.totalCredits);
    expect(tb1.subledgerReconciliation.accountsReceivable.glBalance).toBe(110);
    expect(tb1.subledgerReconciliation.accountsReceivable.subledgerTotal).toBe(110);
    expect(tb1.subledgerReconciliation.accountsReceivable.isReconciled).toBe(true);

    // D. Trial Balance Range (2026-10-01..2026-11-30) -> Opening + Movement + Closing
    const tbRange = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/trial-balance?mode=RANGE&startDate=2026-10-01&endDate=2026-11-30&accountFilter=NON_ZERO',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(tbRange.statusCode).toBe(200);
    const tb2 = tbRange.json().report;
    expect(tb2.mode).toBe('RANGE');
    expect(tb2.isBalanced).toBe(true);
    expect(tb2.periodTotalDebits).toBeGreaterThan(0);
    expect(tb2.periodTotalCredits).toBeGreaterThan(0);

    // E. Balance Sheet As-Of 2026-11-30 -> FY started 2026-04-01, Prior FY = 80.000, Current FY = 200.000, Total Equity = 280.000
    const bsRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/balance-sheet?asOfDate=2026-11-30&compareAsOfDate=2026-03-31',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(bsRes.statusCode).toBe(200);
    const bs = bsRes.json().report;
    expect(bs.fiscalYearStart).toBe('2026-04-01');
    expect(bs.isBalanced).toBe(true);
    expect(bs.discrepancy).toBe(0);
    expect(bs.equity.priorYearsEarnings).toBe(80);
    expect(bs.equity.currentFiscalYearEarnings).toBe(200);
    expect(bs.equity.total).toBe(280);
    expect(bs.assets.total).toBe(bs.totalLiabilitiesAndEquity);
    // Comparison snapshot (2026-03-31) had only 80.000 Equity
    expect(bs.equity.compareTotal).toBe(80);
    expect(bs.equity.difference).toBe(200);

    // F. AccountGroup Parent Filter: selecting root Income group includes child accounts
    const groupsRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/groups/tree',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(groupsRes.statusCode).toBe(200);
    const incomeRoot = (groupsRes.json().groups as Array<{ id: string; rootType: string }>).find(
      (g) => g.rootType === 'INCOME'
    );
    expect(incomeRoot).toBeTruthy();

    const filteredPl = await app.inject({
      method: 'GET',
      url: `/api/v1/accounting/reports/profit-and-loss?startDate=2026-10-01&endDate=2026-11-30&groupIds=${incomeRoot!.id}`,
      headers: { authorization: `Bearer ${token}` },
    });
    expect(filteredPl.statusCode).toBe(200);
    expect(filteredPl.json().report.revenue.total).toBe(200);
    expect(filteredPl.json().report.totalExpenses).toBe(0);

    // G. Custom Expense Category creates its own dedicated 6xxx GL ledger and posts expenses into it
    const customCatRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses/categories',
      headers: { authorization: `Bearer ${token}` },
      payload: { name: 'Fuel & Transport' },
    });
    expect(customCatRes.statusCode).toBe(201);
    const customCat = customCatRes.json().category ?? customCatRes.json();
    expect(customCat.defaultAccount).toBeTruthy();
    expect(customCat.defaultAccount.code).toBe('6100');
    expect(customCat.defaultAccount.name).toBe('Fuel & Transport');

    const fuelExpRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        categoryId: customCat.id,
        description: 'Diesel delivery van',
        amount: 35,
        expenseDate: '2026-11-12',
        paymentMethod: 'CASH',
      },
    });
    expect(fuelExpRes.statusCode).toBe(201);
    const fuelJeId = (fuelExpRes.json().expense ?? fuelExpRes.json()).journalEntryId as string;
    const fuelLines = await rawPrisma.journalLine.findMany({
      where: { journalEntryId: fuelJeId },
      include: { account: { select: { code: true } } },
    });
    expect(fuelLines.some((l) => l.account.code === '6100' && Number(l.debit) === 35)).toBe(true);
  }, 150_000);
});
