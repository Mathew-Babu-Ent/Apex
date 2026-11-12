import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { buildApp } from '../../src/app.js';
import { FastifyInstance } from 'fastify';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('Finance & Account Pages Live Integration', () => {
  let app: FastifyInstance;
  let companyId = '';
  let userId = '';

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    app = await buildApp();
    await app.ready();
  });

  afterAll(async () => {
    if (companyId) {
      await rawPrisma.auditLog.deleteMany({ where: { companyId } });
      await rawPrisma.journalEntry.deleteMany({ where: { companyId } });
      await rawPrisma.account.deleteMany({ where: { companyId } });
      await rawPrisma.documentSequence.deleteMany({ where: { companyId } });
      await rawPrisma.company.deleteMany({ where: { id: companyId } });
    }
    if (userId) {
      await rawPrisma.user.deleteMany({ where: { id: userId } });
    }
    await app.close();
  });

  it('supports Account CRUD with opening balances, manual & edited journals with audit history, transfers, and live statements', async () => {
    const uniqueEmail = `acct-pages-${Date.now()}@apex-test.bh`;

    // 1. Register Company
    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Apex Accounting Audit WLL',
        ownerFullName: 'Zaid Auditor',
        ownerEmail: uniqueEmail,
        ownerPassword: 'StrongPassword2026!',
      },
    });
    expect(regRes.statusCode).toBe(201);
    const regJson = regRes.json();
    const token = regJson.token as string;
    companyId = regJson.company.id as string;
    userId = regJson.user.id as string;

    // 2. Create custom liquid Asset account with opening balance (posts balanced OPENING_BALANCE JE)
    const createAccRes = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        code: '1050',
        name: 'Vault Petty Reserve',
        category: 'ASSET',
        normalBalance: 'DEBIT',
        openingBalance: 100.0,
      },
    });
    expect(createAccRes.statusCode).toBe(201);
    const createdAccId = createAccRes.json().account.id as string;
    expect(createAccRes.json().account.balance).toBe(100);

    // 3. Cannot change category once posted lines exist, CAN rename
    const badCatRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/accounting/accounts/${createdAccId}`,
      headers: { authorization: `Bearer ${token}` },
      payload: { category: 'EXPENSE' },
    });
    expect(badCatRes.statusCode).toBe(400);

    const renameRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/accounting/accounts/${createdAccId}`,
      headers: { authorization: `Bearer ${token}` },
      payload: { name: 'Main Safe Vault' },
    });
    expect(renameRes.statusCode).toBe(200);
    expect(renameRes.json().account.name).toBe('Main Safe Vault');

    // Cannot delete an account that has posted lines
    const delUsedRes = await app.inject({
      method: 'DELETE',
      url: `/api/v1/accounting/accounts/${createdAccId}`,
      headers: { authorization: `Bearer ${token}` },
    });
    expect(delUsedRes.statusCode).toBe(400);

    // Can create & delete an unused custom account cleanly
    const tempAccRes = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        code: '6095',
        name: 'Temporary Unused Account',
        category: 'EXPENSE',
        normalBalance: 'DEBIT',
      },
    });
    expect(tempAccRes.statusCode).toBe(201);
    const tempAccId = tempAccRes.json().account.id as string;

    const delUnusedRes = await app.inject({
      method: 'DELETE',
      url: `/api/v1/accounting/accounts/${tempAccId}`,
      headers: { authorization: `Bearer ${token}` },
    });
    expect(delUnusedRes.statusCode).toBe(200);

    // 4. Liquidity Transfer 1050 -> 1020 Bank (25.000 BHD)
    const xferRes = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/transfers',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        fromAccountCode: '1050',
        toAccountCode: '1020',
        amount: 25.0,
        description: 'Move vault funds to bank',
      },
    });
    expect(xferRes.statusCode).toBe(201);

    // 5. Post Manual Journal Entry (DR 6090 Other Expense 15 BHD / CR 1020 Bank 15 BHD) & edit it
    const manRes = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/journals/manual',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        description: 'Manual courier adjustment',
        lines: [
          { accountCode: '6090', debit: 15.0, credit: 0 },
          { accountCode: '1020', debit: 0, credit: 15.0 },
        ],
      },
    });
    expect(manRes.statusCode).toBe(201);
    const manId = manRes.json().entry.id as string;

    const editJeRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/accounting/journals/${manId}`,
      headers: { authorization: `Bearer ${token}` },
      payload: {
        description: 'Adjusted manual courier fee',
        reasonNote: 'Updated from final courier receipt',
        lines: [
          { accountCode: '6090', debit: 12.0, credit: 0 },
          { accountCode: '1020', debit: 0, credit: 12.0 },
        ],
      },
    });
    expect(editJeRes.statusCode).toBe(200);

    // 6. List Journals includes `date` and `editAudits`
    const listJeRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/journals',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(listJeRes.statusCode).toBe(200);
    const editedJe = (listJeRes.json().entries as Array<{ id: string; date: string; editAudits: unknown[] }>).find(
      (e) => e.id === manId
    );
    expect(editedJe?.date).toBeTruthy();
    expect(editedJe?.editAudits?.length).toBe(1);

    // 7. Reverse the manual JE cleanly & inspect Financial Reports (Trial Balance + Balance Sheet + P&L)
    const revRes = await app.inject({
      method: 'POST',
      url: `/api/v1/accounting/journals/${manId}/reverse`,
      headers: { authorization: `Bearer ${token}` },
      payload: { reason: 'Duplicate entry posted in wrong cost center' },
    });
    expect(revRes.statusCode).toBe(200);

    const [plRes, bsRes, tbRes] = await Promise.all([
      app.inject({ method: 'GET', url: '/api/v1/accounting/reports/profit-and-loss', headers: { authorization: `Bearer ${token}` } }),
      app.inject({ method: 'GET', url: '/api/v1/accounting/reports/balance-sheet', headers: { authorization: `Bearer ${token}` } }),
      app.inject({ method: 'GET', url: '/api/v1/accounting/reports/trial-balance', headers: { authorization: `Bearer ${token}` } }),
    ]);
    expect(plRes.statusCode).toBe(200);
    expect(bsRes.statusCode).toBe(200);
    expect(bsRes.json().report.isBalanced).toBe(true);
    expect(tbRes.statusCode).toBe(200);
    expect(tbRes.json().report.isBalanced).toBe(true);
  });
});
