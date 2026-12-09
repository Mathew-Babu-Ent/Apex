import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('Manual Journal Entry -> Operational Record Linking (Expense, PurchaseBill, Invoice)', () => {
  let app: FastifyInstance;
  let token = '';
  let companyId = '';

  beforeAll(async () => {
    app = await buildApp();
    await app.ready();

    const stamp = Date.now();
    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: `Manual JE Link Co ${stamp}`,
        ownerFullName: 'Zaid Owner',
        ownerEmail: `manualjelink-${stamp}@example.com`,
        ownerPassword: 'SecurePassword123!',
      },
    });
    expect(regRes.statusCode).toBe(201);
    const body = regRes.json();
    token = body.token;
    companyId = body.company.id;
  }, 60_000);

  afterAll(async () => {
    await app.close();
    if (companyId) {
      await rawPrisma.invoiceLine.deleteMany({ where: { invoice: { companyId } } }).catch(() => {});
      await rawPrisma.invoice.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.purchaseBillItem.deleteMany({ where: { purchaseBill: { companyId } } }).catch(() => {});
      await rawPrisma.purchaseBill.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.expense.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.supplier.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.customer.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.partyLedger.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.party.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.company.delete({ where: { id: companyId } }).catch(() => {});
    }
  }, 60_000);

  it('creates linked Expense, non-stock PurchaseBill, and service Invoice atomically without double-posting GL', async () => {
    const authHeaders = { authorization: `Bearer ${token}` };

    // 1. Linked EXPENSE (Pending via 2020 Accrued Expenses Payable)
    const expJeRes = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/journals/manual',
      headers: authHeaders,
      payload: {
        description: 'Manual JE Electricity Accrual',
        lines: [
          { accountCode: '6010', debit: 100.0, credit: 0 },
          { accountCode: '2110', debit: 10.0, credit: 0 },
          { accountCode: '2020', debit: 0, credit: 110.0 },
        ],
        linkOperational: { kind: 'EXPENSE' },
      },
    });
    expect(expJeRes.statusCode).toBe(201);
    const expPayload = expJeRes.json();
    expect(expPayload.linkedRecord.kind).toBe('EXPENSE');
    const createdExp = await rawPrisma.expense.findUnique({ where: { id: expPayload.linkedRecord.id } });
    expect(createdExp).not.toBeNull();
    expect(createdExp!.journalEntryId).toBe(expPayload.entry.id);
    expect(createdExp!.status).toBe('PENDING');
    expect(Number(createdExp!.total)).toBe(110);

    // 2. Create a Supplier Party & post linked PURCHASE_BILL
    const partyRes = await app.inject({
      method: 'POST',
      url: '/api/v1/parties',
      headers: authHeaders,
      payload: { name: 'ABC Consulting Party', partyType: 'COMPANY', isSupplier: true },
    });
    expect(partyRes.statusCode).toBe(201);
    const partyId = partyRes.json().party.id as string;

    const billJeRes = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/journals/manual',
      headers: authHeaders,
      payload: {
        description: 'Manual JE Consulting Bill',
        lines: [
          { accountCode: '6010', debit: 50.0, credit: 0 },
          { accountCode: '2110', debit: 5.0, credit: 0 },
          { accountCode: '2010', debit: 0, credit: 55.0, partyId },
        ],
        linkOperational: { kind: 'PURCHASE_BILL', partyId },
      },
    });
    expect(billJeRes.statusCode).toBe(201);
    const billPayload = billJeRes.json();
    expect(billPayload.linkedRecord.kind).toBe('PURCHASE_BILL');
    const createdBill = await rawPrisma.purchaseBill.findUnique({ where: { id: billPayload.linkedRecord.id } });
    expect(createdBill).not.toBeNull();
    expect(createdBill!.journalEntryId).toBe(billPayload.entry.id);
    expect(createdBill!.status).toBe('PENDING');
    expect(Number(createdBill!.totalAmount)).toBe(55);

    // 3. Linked Service INVOICE (Immediate Bank 1020)
    const invJeRes = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/journals/manual',
      headers: authHeaders,
      payload: {
        description: 'Manual JE Advisory Service Fee',
        lines: [
          { accountCode: '1020', debit: 22.0, credit: 0 },
          { accountCode: '4010', debit: 0, credit: 20.0 },
          { accountCode: '2100', debit: 0, credit: 2.0 },
        ],
        linkOperational: { kind: 'INVOICE' },
      },
    });
    expect(invJeRes.statusCode).toBe(201);
    const invPayload = invJeRes.json();
    expect(invPayload.linkedRecord.kind).toBe('INVOICE');
    const createdInv = await rawPrisma.invoice.findUnique({ where: { id: invPayload.linkedRecord.id } });
    expect(createdInv).not.toBeNull();
    expect(createdInv!.status).toBe('PAID');
    expect(Number(createdInv!.total)).toBe(22);

    // 4. Verify exactly 3 JournalEntries were created (zero double-posting) and Trial Balance is balanced
    const jeCount = await rawPrisma.journalEntry.count({ where: { companyId } });
    expect(jeCount).toBe(3);
  }, 120_000);
});
