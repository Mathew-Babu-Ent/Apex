import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('Payables Integrity, Accrued Expenses (2020) & Third-Party Funding (2030 / 2040 / 3010)', () => {
  let app: FastifyInstance;
  let token = '';
  let companyId = '';
  let userId = '';

  beforeAll(async () => {
    app = await buildApp();
    await app.ready();

    const stamp = Date.now();
    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: `Funding Spec Co ${stamp}`,
        ownerFullName: 'Sara Owner',
        ownerEmail: `fundingspec-${stamp}@example.com`,
        ownerPassword: 'SecurePassword123!',
      },
    });
    expect(regRes.statusCode).toBe(201);
    const body = regRes.json();
    token = body.token;
    companyId = body.company.id;
    userId = body.user.id;
  }, 60_000);

  afterAll(async () => {
    await app.close();
    if (companyId) {
      await rawPrisma.reimbursementSettlement.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.expensePayment.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.paymentAllocation.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.paymentVoucher.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.purchaseBillItem.deleteMany({ where: { purchaseBill: { companyId } } }).catch(() => {});
      await rawPrisma.purchaseBill.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.expense.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.supplier.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.partyLedger.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.party.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.journalEditAudit.deleteMany({ where: { journalEntry: { companyId } } }).catch(() => {});
      await rawPrisma.journalLine.deleteMany({ where: { journalEntry: { companyId } } }).catch(() => {});
      await rawPrisma.journalEntry.updateMany({ where: { companyId }, data: { reversalPairId: null } }).catch(() => {});
      await rawPrisma.journalEntry.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.auditLog.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.company.delete({ where: { id: companyId } }).catch(() => {});
    }
    if (userId) {
      await rawPrisma.user.delete({ where: { id: userId } }).catch(() => {});
    }
  }, 60_000);

  it('Scenario A-F: auto-creates Supplier Party on PurchaseBill, accrues supplier-less Expense to 2020, handles 2030/2040/3010 & reimbursement guards', async () => {
    const authHeaders = { authorization: `Bearer ${token}` };

    // 1. Scenario A: Credit Purchase Bill auto-creates Party + SupplierProfile + AP 2010
    const billRes = await app.inject({
      method: 'POST',
      url: '/api/v1/purchases',
      headers: authHeaders,
      payload: {
        newSupplier: { name: 'Ali Wholesale WLL', phone: '+97333001122' },
        paymentSource: 'CREDIT',
        fundingSource: 'CREDIT',
        items: [{ description: 'Stock Cartons', quantity: 10, unitCost: 10.0, taxRate: 0.1 }],
      },
    });
    expect(billRes.statusCode).toBe(201);
    const bill = billRes.json().bill;
    expect(bill.partyId).toBeTruthy();
    expect(Number(bill.totalAmount)).toBeCloseTo(110.0, 3);
    expect(bill.status).toBe('PENDING');

    // 2. Scenario D: Shareholder pays PENDING Purchase Bill (2010 -> 2040)
    const payBillRes = await app.inject({
      method: 'POST',
      url: `/api/v1/purchases/${bill.id}/pay`,
      headers: authHeaders,
      payload: {
        amount: 110.0,
        paymentSource: 'SHAREHOLDER_LOAN',
        fundedByUserId: userId,
      },
    });
    expect(payBillRes.statusCode).toBe(200);
    expect(payBillRes.json().bill.status).toBe('PAID');
    expect(payBillRes.json().bill.reimbursementStatus).toBe('PENDING');

    // Verify 1010 Cash & 1020 Bank did not move by a single fils when Shareholder paid out-of-pocket
    const tbBeforeReimb = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/trial-balance',
      headers: authHeaders,
    });
    expect(tbBeforeReimb.statusCode).toBe(200);
    const tbAccountsBefore = (tbBeforeReimb.json().accounts ?? tbBeforeReimb.json().rows ?? []) as any[];
    for (const code of ['1010', '1020']) {
      const row = tbAccountsBefore.find((a) => a.code === code);
      if (row) {
        expect(Number(row.closingDebit ?? row.debit ?? 0) - Number(row.closingCredit ?? row.credit ?? 0)).toBeCloseTo(0.0, 3);
      }
    }

    // Reimburse Shareholder (2040 -> 1020)
    const reimbBillRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses/reimbursements/settle',
      headers: authHeaders,
      payload: {
        liabilityAccountCode: '2040',
        disbursementSource: 'BANK_TRANSFER',
        items: [{ sourceType: 'PURCHASE_BILL', sourceId: bill.id, amount: 110.0 }],
      },
    });
    expect(reimbBillRes.statusCode).toBe(201);

    // Reverting bill payment after shareholder reimbursement is blocked (400)
    const blockedRevert = await app.inject({
      method: 'POST',
      url: `/api/v1/purchases/${bill.id}/revert-payment`,
      headers: authHeaders,
      payload: { reason: 'Should fail' },
    });
    expect(blockedRevert.statusCode).toBe(400);

    // 3. Scenario B: Supplier-less Unpaid Expense -> 2020 Accrued Expenses Payable -> partial & full -> revert
    const catsRes = await app.inject({ method: 'GET', url: '/api/v1/expenses/categories', headers: authHeaders });
    const utilCat = (catsRes.json().categories as any[]).find((c) =>
      String(c.name).toLowerCase().includes('electric')
    ) ?? catsRes.json().categories[0];

    const expRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: authHeaders,
      payload: {
        categoryId: utilCat.id,
        description: 'EWA Monthly Bill',
        amount: 55.0,
        taxAmount: 0,
        paymentMethod: 'CREDIT',
        status: 'PENDING',
        payeeName: 'EWA',
      },
    });
    expect(expRes.statusCode).toBe(201);
    const exp = expRes.json().expense;
    expect(exp.status).toBe('PENDING');

    const p1 = await app.inject({
      method: 'POST',
      url: `/api/v1/expenses/${exp.id}/payments`,
      headers: authHeaders,
      payload: { amount: 25.0, paymentSource: 'CASH' },
    });
    expect(p1.statusCode).toBe(201);
    expect(p1.json().expense.status).toBe('PARTIALLY_PAID');

    // Overpayment rejected
    const overP = await app.inject({
      method: 'POST',
      url: `/api/v1/expenses/${exp.id}/payments`,
      headers: authHeaders,
      payload: { amount: 40.0, paymentSource: 'BANK_TRANSFER' },
    });
    expect(overP.statusCode).toBe(400);

    const p2 = await app.inject({
      method: 'POST',
      url: `/api/v1/expenses/${exp.id}/payments`,
      headers: authHeaders,
      payload: { amount: 30.0, paymentSource: 'BANK_TRANSFER' },
    });
    expect(p2.statusCode).toBe(201);
    expect(p2.json().expense.status).toBe('PAID');

    // Revert back to PENDING
    const revExp = await app.inject({
      method: 'POST',
      url: `/api/v1/expenses/${exp.id}/revert-payment`,
      headers: authHeaders,
      payload: { reason: 'Undo test' },
    });
    expect(revExp.statusCode).toBe(200);
    expect(revExp.json().expense.status).toBe('PENDING');

    // 4. Scenario C & E: Employee Reimbursable (2030) + Owner Capital (3010)
    const empExpRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: authHeaders,
      payload: {
        categoryId: utilCat.id,
        description: 'Cleaning supplies out of pocket',
        amount: 20.0,
        taxAmount: 0,
        paymentMethod: 'EMPLOYEE_REIMBURSABLE',
        fundedByUserId: userId,
      },
    });
    expect(empExpRes.statusCode).toBe(201);
    expect(empExpRes.json().expense.reimbursementStatus).toBe('PENDING');

    const capExpRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: authHeaders,
      payload: {
        categoryId: utilCat.id,
        description: 'Owner personal card fixtures',
        amount: 100.0,
        taxAmount: 0,
        paymentMethod: 'OWNER_CAPITAL',
        fundedByUserId: userId,
      },
    });
    expect(capExpRes.statusCode).toBe(201);
    expect(capExpRes.json().expense.reimbursementStatus).toBeNull();

    // 5. Reject free-text-only shareholder label without User or Party (400)
    const looseLabelRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: authHeaders,
      payload: {
        categoryId: utilCat.id,
        description: 'Loose name test',
        amount: 15.0,
        taxAmount: 0,
        paymentMethod: 'SHAREHOLDER_LOAN',
        fundedByLabel: 'Silent Partner Typo',
      },
    });
    expect(looseLabelRes.statusCode).toBe(400);

    // 6. Silent / Non-User Shareholder linked via Party succeeds cleanly
    const partnerPartyId = bill.partyId as string;

    const silentLoanRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: authHeaders,
      payload: {
        categoryId: utilCat.id,
        description: 'Silent Partner funded expense',
        amount: 40.0,
        taxAmount: 0,
        paymentMethod: 'SHAREHOLDER_LOAN',
        fundedByPartyId: partnerPartyId,
      },
    });
    expect(silentLoanRes.statusCode).toBe(201);
    expect(silentLoanRes.json().expense.fundedByPartyId).toBe(partnerPartyId);
    expect(silentLoanRes.json().expense.reimbursementStatus).toBe('PENDING');
  }, 240_000);
});
