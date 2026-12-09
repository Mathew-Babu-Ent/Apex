import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('Unpaid Expenses (CREDIT -> AP 2010), Payables Aging & Payment Voucher Settlement', () => {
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
        companyName: `Unpaid Exp Co ${stamp}`,
        ownerFullName: 'Owner Tester',
        ownerEmail: `unpaid-exp-${stamp}@example.com`,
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
      await rawPrisma.paymentAllocation.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.paymentVoucher.deleteMany({ where: { companyId } }).catch(() => {});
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

  it('creates unpaid CREDIT expense -> AP 2010 & Payables Aging -> settles partially & fully via Payment Voucher -> supports voiding', async () => {
    const authHeaders = { authorization: `Bearer ${token}` };

    // 1. Load categories & create a Supplier
    const catsRes = await app.inject({ method: 'GET', url: '/api/v1/expenses/categories', headers: authHeaders });
    expect(catsRes.statusCode).toBe(200);
    const officeCat = (catsRes.json().categories as any[]).find((c) =>
      String(c.name).toLowerCase().includes('office')
    );
    expect(officeCat).toBeDefined();

    const supRes = await app.inject({
      method: 'POST',
      url: '/api/v1/suppliers',
      headers: authHeaders,
      payload: { name: 'Al Noor Stationery WLL' },
    });
    expect(supRes.statusCode).toBe(201);
    const supplierId = supRes.json().supplier.id as string;

    // 2. Supplier-less CREDIT expense accrues cleanly to 2020 Accrued Expenses Payable (PENDING)
    const accruedRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: authHeaders,
      payload: {
        categoryId: officeCat.id,
        description: 'Printer paper on credit (accrued 2020)',
        amount: 25.0,
        taxAmount: 0,
        paymentMethod: 'CREDIT',
      },
    });
    expect(accruedRes.statusCode).toBe(201);
    expect(accruedRes.json().expense.status).toBe('PENDING');

    // 3. Create valid CREDIT expense
    const expRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: authHeaders,
      payload: {
        categoryId: officeCat.id,
        supplierId,
        description: 'Toner & Office Supplies on Credit',
        amount: 50.0,
        taxAmount: 0,
        paymentMethod: 'CREDIT',
        dueDate: new Date(Date.now() + 7 * 86400000).toISOString(),
      },
    });
    expect(expRes.statusCode).toBe(201);
    const exp = expRes.json().expense;
    expect(exp.status).toBe('PENDING');
    expect(Number(exp.balanceDue)).toBeCloseTo(50.0, 3);
    expect(Number(exp.paidAmount)).toBeCloseTo(0.0, 3);

    // 4. Verify Payables Aging includes the unpaid expense
    const agingRes = await app.inject({
      method: 'GET',
      url: '/api/v1/aging/payables',
      headers: authHeaders,
    });
    expect(agingRes.statusCode).toBe(200);
    const agingBody = agingRes.json();
    expect(Number(agingBody.summary.totalOutstanding)).toBeCloseTo(50.0, 3);
    const supRow = (agingBody.parties as any[]).find((p) => p.partyName === 'Al Noor Stationery WLL');
    expect(supRow).toBeDefined();
    const drillRes = await app.inject({
      method: 'GET',
      url: `/api/v1/aging/payables?partyId=${supRow.partyId}`,
      headers: authHeaders,
    });
    expect(drillRes.statusCode).toBe(200);
    const drillRow = (drillRes.json().parties as any[])[0];
    expect(drillRow.documents.some((d: any) => d.id === exp.id && d.documentType === 'EXPENSE')).toBe(true);

    // 5. Partial Payment Voucher (20.000 BHD)
    const pv1Res = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/payment',
      headers: authHeaders,
      payload: {
        supplierId,
        expenseId: exp.id,
        expenseAllocations: [{ expenseId: exp.id, amount: 20.0 }],
        paymentMethod: 'BANK',
        amount: 20.0,
      },
    });
    expect(pv1Res.statusCode).toBe(201);
    const pv1Id = pv1Res.json().paymentVoucher.id as string;

    // 6. Verify expense is PARTIAL with 30.000 BHD remaining, and editing amount is locked
    const listPartialRes = await app.inject({ method: 'GET', url: '/api/v1/expenses?status=PARTIAL', headers: authHeaders });
    expect(listPartialRes.statusCode).toBe(200);
    const partialExp = (listPartialRes.json().expenses as any[]).find((e) => e.id === exp.id);
    expect(partialExp).toBeDefined();
    expect(Number(partialExp.paidAmount)).toBeCloseTo(20.0, 3);
    expect(Number(partialExp.balanceDue)).toBeCloseTo(30.0, 3);

    const lockedEditRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/expenses/${exp.id}`,
      headers: authHeaders,
      payload: { amount: 60.0 },
    });
    expect(lockedEditRes.statusCode).toBe(400);

    // 7. Reject overpayment (35.000 BHD > 30.000 BHD)
    const overPayRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/payment',
      headers: authHeaders,
      payload: {
        supplierId,
        expenseId: exp.id,
        expenseAllocations: [{ expenseId: exp.id, amount: 35.0 }],
        paymentMethod: 'CASH',
        amount: 35.0,
      },
    });
    expect(overPayRes.statusCode).toBe(400);

    // 8. Final settlement (30.000 BHD)
    const pv2Res = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/payment',
      headers: authHeaders,
      payload: {
        supplierId,
        expenseId: exp.id,
        expenseAllocations: [{ expenseId: exp.id, amount: 30.0 }],
        paymentMethod: 'CASH',
        amount: 30.0,
      },
    });
    expect(pv2Res.statusCode).toBe(201);

    const agingAfterRes = await app.inject({ method: 'GET', url: '/api/v1/aging/payables', headers: authHeaders });
    expect(agingAfterRes.statusCode).toBe(200);
    expect(Number(agingAfterRes.json().summary.totalOutstanding)).toBeCloseTo(0.0, 3);

    // 9. Void first Payment Voucher -> balanceDue restores to 20.000 BHD (PARTIAL)
    const voidRes = await app.inject({
      method: 'POST',
      url: `/api/v1/vouchers/payment/${pv1Id}/void`,
      headers: authHeaders,
      payload: { reason: 'Test void' },
    });
    expect(voidRes.statusCode).toBe(200);

    const listAfterVoid = await app.inject({ method: 'GET', url: '/api/v1/expenses', headers: authHeaders });
    const restored = (listAfterVoid.json().expenses as any[]).find((e) => e.id === exp.id);
    expect(restored.status).toBe('PARTIAL');
    expect(Number(restored.balanceDue)).toBeCloseTo(20.0, 3);
  });
});
