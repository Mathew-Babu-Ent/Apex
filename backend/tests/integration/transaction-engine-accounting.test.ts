import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import Decimal from 'decimal.js';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';
import { TransactionEngine } from '../../src/modules/transactions/transaction.engine.js';
import { JournalService } from '../../src/modules/accounting/journal.service.js';

describe('Phase 4: Central Transaction Engine & Accounting Core', () => {
  let app: FastifyInstance;
  let ownerToken: string;
  let cashierToken: string;
  let companyId = '';
  let userId = '';
  let cashierUserId = '';

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    app = await buildApp();
    await app.ready();

    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Apex Accounting Core Test WLL',
        ownerFullName: 'Core Test Owner',
        ownerEmail: `tx.owner.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const loginBody = regRes.json();
    ownerToken = loginBody.token;
    companyId = loginBody.company.id;
    userId = loginBody.user.id;

    const cashierRole = await rawPrisma.role.findFirstOrThrow({
      where: { companyId, name: 'Cashier' },
    });
    const invRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: { email: `tx.cashier.${Date.now()}@apex-test.bh`, roleId: cashierRole.id },
    });
    const cashierRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: invRes.json().token,
        fullName: 'Core Test Cashier',
        password: 'Apex2026Secure!',
      },
    });
    cashierToken = cashierRes.json().token;
    cashierUserId = cashierRes.json().user.id;
  });

  afterAll(async () => {
    if (companyId) {
      await rawPrisma.auditLog.deleteMany({ where: { companyId } });
      await rawPrisma.journalEntry.deleteMany({ where: { companyId } });
      await rawPrisma.company.deleteMany({ where: { id: companyId } });
    }
    const uids = [userId, cashierUserId].filter(Boolean);
    if (uids.length > 0) {
      await rawPrisma.user.deleteMany({ where: { id: { in: uids } } });
    }
    await app.close();
    await rawPrisma.$disconnect();
  });

  it('1. Central Transaction Engine processes SALE_CASH event atomically', async () => {
    // Scenario: Customer buys goods for 100.000 BHD net + 10.000 BHD VAT (10%), total 110.000 BHD cash.
    // Goods had historical AVCO cost of 45.000 BHD.
    const journalEntry = await TransactionEngine.executeTransaction('SALE_CASH', {
      companyId,
      userId,
      referenceId: 'sale-test-001',
      referenceNumber: 'REC-2026-9001',
      description: 'POS Cash Sale #REC-2026-9001',
      subtotal: new Decimal('100.000'),
      taxAmount: new Decimal('10.000'),
      totalAmount: new Decimal('110.000'),
      costOfGoodsSold: new Decimal('45.000'),
      paymentAccountCode: '1010', // Cash on Hand
    });

    expect(journalEntry.id).toBeDefined();
    expect(journalEntry.entryNumber).toMatch(/^JE-\d{4}-\d{4}$/);
    expect(journalEntry.status).toBe('POSTED');
    expect(journalEntry.lines.length).toBe(5);

    // Calculate sum of debits and sum of credits
    const totalDebit = journalEntry.lines.reduce((sum, l) => sum.add(new Decimal(l.debit.toString())), new Decimal(0));
    const totalCredit = journalEntry.lines.reduce((sum, l) => sum.add(new Decimal(l.credit.toString())), new Decimal(0));

    expect(totalDebit.toFixed(3)).toBe('155.000'); // 110 Cash + 45 COGS
    expect(totalCredit.toFixed(3)).toBe('155.000'); // 100 Sales + 10 VAT + 45 Inventory
    expect(totalDebit.equals(totalCredit)).toBe(true);
  });

  it('2. Central Transaction Engine processes SALE_CREDIT event with Accounts Receivable', async () => {
    const journalEntry = await TransactionEngine.executeTransaction('SALE_CREDIT', {
      companyId,
      userId,
      referenceId: 'inv-test-002',
      referenceNumber: 'INV-2026-9002',
      description: 'Credit Sale Invoice #INV-2026-9002',
      subtotal: new Decimal('250.000'),
      taxAmount: new Decimal('25.000'),
      totalAmount: new Decimal('275.000'),
      costOfGoodsSold: new Decimal('110.000'),
      customerId: 'cust-001',
    });

    expect(journalEntry.status).toBe('POSTED');
    // Line 0 must be Accounts Receivable (1200) debit for 275.000 BHD
    const arLine = journalEntry.lines.find((l) => l.account.code === '1200');
    expect(arLine).toBeDefined();
    expect(new Decimal(arLine!.debit.toString()).toFixed(3)).toBe('275.000');
  });

  it('3. Central Transaction Engine processes SALE_REFUND reversing revenue and restoring stock', async () => {
    const journalEntry = await TransactionEngine.executeTransaction('SALE_REFUND', {
      companyId,
      userId,
      referenceId: 'ref-test-003',
      referenceNumber: 'REF-2026-9003',
      description: 'Customer Refund for returned items #REF-2026-9003',
      subtotal: new Decimal('50.000'),
      taxAmount: new Decimal('5.000'),
      totalAmount: new Decimal('55.000'),
      costOfGoodsSold: new Decimal('20.000'),
      refundAccountCode: '1010',
    });

    expect(journalEntry.status).toBe('POSTED');
    // Revenue (4010) must be DEBITED by 50.000 (reversing revenue)
    const revLine = journalEntry.lines.find((l) => l.account.code === '4010');
    expect(new Decimal(revLine!.debit.toString()).toFixed(3)).toBe('50.000');

    // Inventory (1300) must be DEBITED by 20.000 (stock returned to shelf)
    const invLine = journalEntry.lines.find((l) => l.account.code === '1300');
    expect(new Decimal(invLine!.debit.toString()).toFixed(3)).toBe('20.000');
  });

  it('4. Central Transaction Engine processes EXPENSE_PAYMENT with Input VAT', async () => {
    // Scenario: Monthly office rent 300.000 BHD paid by Bank
    const journalEntry = await TransactionEngine.executeTransaction('EXPENSE_PAYMENT', {
      companyId,
      userId,
      referenceId: 'exp-test-004',
      referenceNumber: 'EXP-2026-9004',
      description: 'Office Rent Payment',
      expenseAccountCode: '6010', // Rent Expense
      amount: new Decimal('300.000'),
      taxAmount: new Decimal('30.000'), // 10% Input VAT
      totalAmount: new Decimal('330.000'),
      paymentAccountCode: '1020', // Bank Account
    });

    expect(journalEntry.status).toBe('POSTED');
    const bankLine = journalEntry.lines.find((l) => l.account.code === '1020');
    expect(new Decimal(bankLine!.credit.toString()).toFixed(3)).toBe('330.000');
  });

  it('5. Double-Entry Invariant: Rejects manual journal entry if debits != credits', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/journals/manual',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
      payload: {
        description: 'Erroneous unbalanced entry',
        lines: [
          { accountCode: '1010', debit: 100.0, credit: 0 },
          { accountCode: '4010', debit: 0, credit: 95.0 }, // UNBALANCED by 5 BHD!
        ],
      },
    });

    expect(res.statusCode).toBe(422);
    const body = res.json();
    expect(body.code).toBe('UNBALANCED_JOURNAL_ENTRY');
    expect(body.message).toContain('Accounting Invariant Violation');
  });

  it('6. GAAP/IFRS Reversal: Can reverse a posted entry with compensating entry and status tracking', async () => {
    // 1. Post a valid manual entry
    const postRes = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/journals/manual',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
      payload: {
        description: 'Test entry to be reversed',
        lines: [
          { accountCode: '1030', debit: 25.0, credit: 0 },
          { accountCode: '1010', debit: 0, credit: 25.0 },
        ],
      },
    });

    expect(postRes.statusCode).toBe(201);
    const originalEntry = postRes.json().entry;

    // 2. Reverse the entry
    const reverseRes = await app.inject({
      method: 'POST',
      url: `/api/v1/accounting/journals/${originalEntry.id}/reverse`,
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
      payload: {
        reason: 'Correction of petty cash allocation',
      },
    });

    expect(reverseRes.statusCode).toBe(200);
    const reverseBody = reverseRes.json();
    expect(reverseBody.status).toBe('REVERSED');
    expect(reverseBody.reversalEntryNumber).toBeDefined();

    // 3. Verify original entry now has status REVERSED in database
    const verifyOriginal = await JournalService.getEntryById(companyId, originalEntry.id);
    expect(verifyOriginal.status).toBe('REVERSED');
    expect(verifyOriginal.reversalPairId).toBe(reverseBody.reversalEntry.id);

    // 4. Attempting to reverse it a second time should be rejected
    const secondReverseRes = await app.inject({
      method: 'POST',
      url: `/api/v1/accounting/journals/${originalEntry.id}/reverse`,
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
      payload: {
        reason: 'Accidental double reversal',
      },
    });
    expect(secondReverseRes.statusCode).toBe(400);
  });

  it('7. Permission check: Cashier is forbidden from reversing journal entries', async () => {
    const validUuid = '00000000-0000-0000-0000-000000000001';
    const res = await app.inject({
      method: 'POST',
      url: `/api/v1/accounting/journals/${validUuid}/reverse`,
      headers: {
        authorization: `Bearer ${cashierToken}`,
      },
      payload: {
        reason: 'Cashier trying to reverse',
      },
    });

    expect(res.statusCode).toBe(403);
  });

  it('8. GET /api/v1/accounting/accounts returns full Chart of Accounts', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/accounts',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.accounts.length).toBeGreaterThanOrEqual(15);
    expect(body.accounts.some((a: { code: string }) => a.code === '1010')).toBe(true);
    expect(body.accounts.some((a: { code: string }) => a.code === '2100')).toBe(true);
  });
});
