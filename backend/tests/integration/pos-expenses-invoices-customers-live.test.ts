import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('V1.0.1 POS, Expenses, Unified Invoices & Customers Tabs Live Integration', () => {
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
        companyName: `V101 Full Suite Co ${stamp}`,
        ownerFullName: 'Owner Tester',
        ownerEmail: `fullsuite-${stamp}@example.com`,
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
      await rawPrisma.salePayment.deleteMany({ where: { sale: { companyId } } }).catch(() => {});
      await rawPrisma.saleLine.deleteMany({ where: { sale: { companyId } } }).catch(() => {});
      await rawPrisma.invoiceLine.deleteMany({ where: { invoice: { companyId } } }).catch(() => {});
      await rawPrisma.invoice.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.sale.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.expense.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.stockMovement.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.product.deleteMany({ where: { companyId } }).catch(() => {});
      await rawPrisma.customer.deleteMany({ where: { companyId } }).catch(() => {});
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
    await rawPrisma.$disconnect();
  }, 60_000);

  it('auto-provisions Other expense category + 6090 account, records receipt, syncs POS -> Sales Invoice, Expenses & Purchases in Billing, and manages Customer Tabs & Payables', async () => {
    // 1. Verify Expenses categories include "Other" -> 6090
    const catsRes = await app.inject({
      method: 'GET',
      url: '/api/v1/expenses/categories',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(catsRes.statusCode).toBe(200);
    const categories = catsRes.json().categories as Array<{ id: string; name: string; defaultAccount?: { code: string } }>;
    const otherCat = categories.find((c) => c.name === 'Other');
    expect(otherCat).toBeDefined();
    expect(otherCat?.defaultAccount?.code).toBe('6090');

    // 2. Record an "Other" expense paid from CASH with image attachment -> verify GL 6090 (+5) and 1010 (-5)
    const expRes = await app.inject({
      method: 'POST',
      url: '/api/v1/expenses',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        categoryId: otherCat!.id,
        description: 'Courier delivery fee',
        amount: 5.0,
        taxAmount: 0,
        paymentMethod: 'CASH',
        receiptFileName: 'courier.png',
        receiptFileData: 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB',
      },
    });
    expect(expRes.statusCode).toBe(201);
    const expId = expRes.json().expense.id as string;

    const expRecRes = await app.inject({
      method: 'GET',
      url: `/api/v1/expenses/${expId}/receipt`,
      headers: { authorization: `Bearer ${token}` },
    });
    expect(expRecRes.statusCode).toBe(200);
    expect(expRecRes.json().receipt.receiptFileName).toBe('courier.png');

    // 3. Create Customer with category TAB & test Walk-in Invoice creation with zero prerequisite
    const walkInInvRes = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        dueDate: '2026-12-31',
        lines: [{ description: 'Walk-in Consulting', quantity: 1, unitPrice: 10.0, taxRate: 0.1 }],
      },
    });
    expect(walkInInvRes.statusCode).toBe(201);

    const custRes = await app.inject({
      method: 'POST',
      url: '/api/v1/customers',
      headers: { authorization: `Bearer ${token}` },
      payload: { name: 'Khalid Coffee Tab', category: 'TAB', phone: '+973 39001122' },
    });
    expect(custRes.statusCode).toBe(201);
    const tabCustId = custRes.json().customer.id as string;

    // 4. Stock product + POS Checkout on Customer Tab ("CREDIT") -> verify Invoice created + AR receivable updated
    const stockRes = await app.inject({
      method: 'POST',
      url: '/api/v1/inventory/stock-log',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        mode: 'NEW_PRODUCT',
        name: 'Karak Cup',
        sku: 'PR-001',
        purchaseCost: 1.0,
        sellingPrice: 2.0,
        initialStock: 10,
        paymentMethod: 'CASH',
      },
    });
    expect(stockRes.statusCode).toBe(201);
    const productId = stockRes.json().product.id as string;

    // Total for 2 items @ 2.000 + 10% VAT = 4.400 BHD on Tab
    const posRes = await app.inject({
      method: 'POST',
      url: '/api/v1/pos/checkout',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        customerId: tabCustId,
        items: [{ productId, quantity: 2 }],
        payments: [{ method: 'CREDIT', amount: 4.4 }],
      },
    });
    expect(posRes.statusCode).toBe(201);
    expect(posRes.json().invoiceId).toBeTruthy();

    // 5. Verify Unified GET /invoices includes Sales (POS + Walk-in), Purchases (Stock), and Expenses/Other
    const invListRes = await app.inject({
      method: 'GET',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${token}` },
    });
    expect(invListRes.statusCode).toBe(200);
    const invs = invListRes.json().invoices as Array<{ invoiceType: string; categoryLabel: string }>;
    expect(invs.some((i) => i.categoryLabel === 'Sales / POS')).toBe(true);
    expect(invs.some((i) => i.categoryLabel === 'Purchases / Stock')).toBe(true);
    expect(invs.some((i) => i.categoryLabel === 'Expenses/Other')).toBe(true);

    // 6. Verify Customer Receivables == 4.400, collect payment via BANK, add & settle Payable -> check GL balances
    const custList1 = await app.inject({
      method: 'GET',
      url: '/api/v1/customers?category=TAB',
      headers: { authorization: `Bearer ${token}` },
    });
    const tabCust1 = (custList1.json().customers as Array<{ id: string; receivablesBalance: number }>).find(
      (c) => c.id === tabCustId
    );
    expect(tabCust1?.receivablesBalance).toBe(4.4);

    const collectRes = await app.inject({
      method: 'POST',
      url: `/api/v1/customers/${tabCustId}/tab-transactions`,
      headers: { authorization: `Bearer ${token}` },
      payload: { action: 'COLLECT_PAYMENT', amount: 4.4, paymentMethod: 'BANK', description: 'Settled POS tab' },
    });
    expect(collectRes.statusCode).toBe(201);

    const addPayableRes = await app.inject({
      method: 'POST',
      url: `/api/v1/customers/${tabCustId}/tab-transactions`,
      headers: { authorization: `Bearer ${token}` },
      payload: { action: 'ADD_PAYABLE', amount: 3.0, description: 'Container deposit payable' },
    });
    expect(addPayableRes.statusCode).toBe(201);

    const settlePayableRes = await app.inject({
      method: 'POST',
      url: `/api/v1/customers/${tabCustId}/tab-transactions`,
      headers: { authorization: `Bearer ${token}` },
      payload: { action: 'SETTLE_PAYABLE', amount: 1.0, paymentMethod: 'CASH' },
    });
    expect(settlePayableRes.statusCode).toBe(201);

    const custList2 = await app.inject({
      method: 'GET',
      url: '/api/v1/customers',
      headers: { authorization: `Bearer ${token}` },
    });
    const tabCust2 = (custList2.json().customers as Array<{ id: string; receivablesBalance: number; payablesBalance: number }>).find(
      (c) => c.id === tabCustId
    );
    expect(tabCust2?.receivablesBalance).toBe(0);
    expect(tabCust2?.payablesBalance).toBe(2);

    // Verify 6090 Other Expenses balance = 5.0 (expense) + 3.0 (payable) = 8.0; 2010 AP balance = 2.0
    const accRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${token}` },
    });
    const accts = accRes.json().accounts as Array<{ code: string; balance: number }>;
    expect(accts.find((a) => a.code === '6090')?.balance).toBe(8);
    expect(accts.find((a) => a.code === '2010')?.balance).toBe(2);
  }, 120_000);
});
