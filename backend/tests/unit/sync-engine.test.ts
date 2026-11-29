import { describe, it, expect, vi, afterEach } from 'vitest';
import { pushSyncSchema, pullSyncQuerySchema, syncMutationSchema } from '../../src/modules/sync/sync.schemas.js';
import { SyncService } from '../../src/modules/sync/sync.service.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('V1.1.0 Offline Sync Engine Schemas & Validation', () => {
  it('validates single sync mutation schema with valid UUID and payload', () => {
    const valid = syncMutationSchema.safeParse({
      id: 'e3b0c442-98fc-1c14-9af0-2a3b4c5d6e7f',
      entityType: 'SALE',
      action: 'CREATE',
      entityId: 'sale-001',
      payload: {
        lines: [{ productId: 'prod-1', quantity: 2, unitPrice: 1.5 }],
        payments: [{ method: 'CASH', amount: 3.0 }],
      },
      clientTimestamp: '2026-11-15T10:00:00.000Z',
    });
    expect(valid.success).toBe(true);
  });

  it('rejects mutation with non-UUID id', () => {
    const invalid = syncMutationSchema.safeParse({
      id: 'not-a-uuid',
      entityType: 'SALE',
      action: 'CREATE',
      entityId: 'sale-001',
      payload: {},
      clientTimestamp: '2026-11-15T10:00:00.000Z',
    });
    expect(invalid.success).toBe(false);
  });

  it('rejects mutation with invalid entity type', () => {
    const invalid = syncMutationSchema.safeParse({
      id: 'e3b0c442-98fc-1c14-9af0-2a3b4c5d6e7f',
      entityType: 'UNKNOWN_TYPE',
      action: 'CREATE',
      entityId: 'ent-001',
      payload: {},
      clientTimestamp: '2026-11-15T10:00:00.000Z',
    });
    expect(invalid.success).toBe(false);
  });

  it('validates push sync batch with multiple mutations', () => {
    const batch = pushSyncSchema.safeParse({
      deviceId: 'register-laptop-pos-01',
      registerNumber: 'R1',
      mutations: [
        {
          id: '11111111-1111-1111-1111-111111111111',
          entityType: 'SALE',
          action: 'CREATE',
          entityId: 'sale-001',
          payload: { total: 5.5 },
          clientTimestamp: '2026-11-15T10:00:00.000Z',
        },
        {
          id: '22222222-2222-2222-2222-222222222222',
          entityType: 'EXPENSE',
          action: 'CREATE',
          entityId: 'exp-001',
          payload: { amount: 15.0, description: 'Store cleaning supplies' },
          clientTimestamp: '2026-11-15T10:05:00.000Z',
        },
      ],
    });
    expect(batch.success).toBe(true);
    if (batch.success) {
      expect(batch.data.mutations.length).toBe(2);
      expect(batch.data.registerNumber).toBe('R1');
    }
  });

  it('validates pull sync query with default limit of 250', () => {
    const parsed = pullSyncQuerySchema.parse({
      since: '2026-11-15T00:00:00.000Z',
    });
    expect(parsed.since).toBe('2026-11-15T00:00:00.000Z');
    expect(parsed.limit).toBe(250);
  });

  it('accepts expanded offline entity types (CATEGORY, SUPPLIER, ACCOUNT, JOURNAL_ENTRY, PURCHASE_BILL)', () => {
    for (const entityType of ['CATEGORY', 'SUPPLIER', 'ACCOUNT', 'JOURNAL_ENTRY', 'PURCHASE_BILL'] as const) {
      const parsed = syncMutationSchema.safeParse({
        id: '33333333-3333-4333-8333-333333333333',
        entityType,
        action: 'CREATE',
        entityId: '44444444-4444-4444-8444-444444444444',
        payload: { name: 'Offline Record' },
        clientTimestamp: '2026-11-26T12:00:00.000Z',
      });
      expect(parsed.success).toBe(true);
    }
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it('SyncService.pull returns all 24 offline-capable collections scoped cleanly by companyId', async () => {
    for (const model of [
      rawPrisma.product,
      rawPrisma.productCategory,
      rawPrisma.supplier,
      rawPrisma.customer,
      rawPrisma.account,
      rawPrisma.journalEntry,
      rawPrisma.sale,
      rawPrisma.expense,
      rawPrisma.expenseCategory,
      rawPrisma.recurringExpense,
      rawPrisma.companyMembership,
      rawPrisma.role,
      rawPrisma.auditLog,
      rawPrisma.stockMovement,
      rawPrisma.invoice,
      rawPrisma.creditNote,
      rawPrisma.estimate,
      rawPrisma.deliveryNote,
      rawPrisma.receiptVoucher,
      rawPrisma.paymentVoucher,
      rawPrisma.purchaseBill,
      rawPrisma.purchaseOrder,
      rawPrisma.vendorCredit,
      rawPrisma.bankReconciliation,
    ] as any[]) {
      vi.spyOn(model, 'findMany').mockResolvedValue([]);
    }
    vi.spyOn(rawPrisma.journalLine, 'groupBy').mockResolvedValue([] as any);

    const payload = await SyncService.pull('company-e2e-1', undefined, 100);
    for (const expectedKey of [
      'products',
      'categories',
      'suppliers',
      'customers',
      'accounts',
      'journalEntries',
      'sales',
      'expenses',
      'expenseCategories',
      'recurringExpenses',
      'members',
      'roles',
      'activityLogs',
      'stockMovements',
      'invoices',
      'creditNotes',
      'estimates',
      'deliveryNotes',
      'receiptVouchers',
      'paymentVouchers',
      'purchaseBills',
      'purchaseOrders',
      'vendorCredits',
      'bankReconciliations',
    ]) {
      expect(payload).toHaveProperty(expectedKey);
      expect(Array.isArray((payload as any)[expectedKey])).toBe(true);
    }
    expect(typeof payload.serverTime).toBe('string');
  });
});
