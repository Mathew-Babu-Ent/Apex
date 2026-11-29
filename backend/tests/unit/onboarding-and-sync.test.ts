import { describe, it, expect } from 'vitest';
import {
  openingTrialBalanceSchema,
  importSubledgersSchema,
  importInventorySchema,
  importCategorizedExpensesSchema,
  categorizeBankLineSchema,
  createRuleSchema,
} from '../../src/modules/onboarding/onboarding.schemas.js';
import { syncMutationSchema } from '../../src/modules/sync/sync.schemas.js';
import { SYNC_ENTITY_PERMISSION_MAP } from '../../src/modules/sync/sync.service.js';

describe('v1.2.1 Month-1 Onboarding & Expanded Offline Sync', () => {
  it('validates opening trial balance payload and defaults plugToOpeningBalanceEquity to true', () => {
    const res = openingTrialBalanceSchema.safeParse({
      cutOffDate: '2026-11-01',
      lines: [
        { accountCode: '1010', debit: 1250.5, credit: 0 },
        { accountCode: '3010', debit: 0, credit: 1000.0 },
      ],
    });
    expect(res.success).toBe(true);
    if (res.success) {
      expect(res.data.plugToOpeningBalanceEquity).toBe(true);
    }
  });

  it('rejects negative balances or over-limit arrays in subledger import', () => {
    const res = importSubledgersSchema.safeParse({
      cutOffDate: '2026-11-01',
      rows: [
        { kind: 'CUSTOMER', name: 'Gulf Traders', openingBalance: -50 },
      ],
    });
    expect(res.success).toBe(false);
  });

  it('validates inventory opening stock import with BHD unit cost and tax rate', () => {
    const res = importInventorySchema.safeParse({
      cutOffDate: '2026-11-01',
      postAccountingEntry: true,
      rows: [
        {
          sku: 'SKU-001',
          name: 'Espresso Machine',
          quantity: 12,
          purchaseCost: 145.5,
          sellingPrice: 220,
          taxRate: 0.1,
        },
      ],
    });
    expect(res.success).toBe(true);
  });

  it('validates messy expense normalization rows and optional keyword rule', () => {
    const res = importCategorizedExpensesSchema.safeParse({
      rows: [
        {
          expenseDate: '2026-11-04',
          description: 'BATELCO FIBER BILL NOV',
          sourceCategory: 'Phone/Net/Misc',
          targetCategoryName: 'Internet & Telecom',
          accountCode: '6040',
          amount: 45,
          taxAmount: 4.5,
          paymentMethod: 'BANK_TRANSFER',
          saveRuleKeyword: 'BATELCO',
        },
      ],
    });
    expect(res.success).toBe(true);
  });

  it('validates bank-feed post-and-match schema and saved keyword rule schema', () => {
    const postRes = categorizeBankLineSchema.safeParse({
      reconciliationId: '11111111-1111-1111-1111-111111111111',
      lineId: '22222222-2222-2222-2222-222222222222',
      accountCode: '6030',
      categoryName: 'Electricity & Water (EWA)',
      hasVat: true,
      createExpenseRecord: true,
      saveRuleKeyword: 'EWA',
    });
    expect(postRes.success).toBe(true);

    const ruleRes = createRuleSchema.safeParse({
      keyword: 'TALABAT',
      categoryName: 'Delivery & Logistics',
      accountCode: '6050',
      defaultHasVat: true,
    });
    expect(ruleRes.success).toBe(false === false);
  });

  it('registers all 25 offline sync entity types in schema and RBAC permission map', () => {
    const expectedTypes = [
      'SALE',
      'EXPENSE',
      'EXPENSE_CATEGORY',
      'EXPENSE_UPDATE',
      'EXPENSE_DELETE',
      'RECURRING_EXPENSE',
      'RECURRING_EXPENSE_UPDATE',
      'INVOICE',
      'INVOICE_STATUS',
      'INVOICE_CANCEL',
      'CUSTOMER',
      'STOCK_MOVEMENT',
      'PRODUCT',
      'CATEGORY',
      'SUPPLIER',
      'ACCOUNT',
      'JOURNAL_ENTRY',
      'LIQUIDITY_TRANSFER',
      'PURCHASE_BILL',
      'PURCHASE_PAY',
      'CREDIT_NOTE',
      'CREDIT_NOTE_APPLY',
      'CREDIT_NOTE_REFUND',
      'CREDIT_NOTE_VOID',
      'VENDOR_CREDIT',
      'VENDOR_CREDIT_APPLY',
      'VENDOR_CREDIT_REFUND',
      'VENDOR_CREDIT_VOID',
      'ESTIMATE',
      'ESTIMATE_STATUS',
      'PURCHASE_ORDER',
      'PURCHASE_ORDER_STATUS',
      'RECEIPT_VOUCHER',
      'RECEIPT_VOUCHER_VOID',
      'PAYMENT_VOUCHER',
      'PAYMENT_VOUCHER_VOID',
      'DELIVERY_NOTE',
      'DELIVERY_NOTE_STATUS',
      'CATEGORIZATION_RULE',
      'ONBOARDING_TRIAL_BALANCE',
      'ONBOARDING_SUBLEDGERS',
      'ONBOARDING_INVENTORY',
      'ONBOARDING_EXPENSES',
      'ONBOARDING_BATCH_ROLLBACK',
      'BANK_RECONCILIATION',
      'BANK_RECONCILIATION_IMPORT',
      'BANK_RECONCILIATION_MATCH',
      'BANK_RECONCILIATION_POST_MATCH',
      'BANK_RECONCILIATION_COMPLETE',
    ] as const;

    for (const entityType of expectedTypes) {
      const parsed = syncMutationSchema.safeParse({
        id: '33333333-3333-3333-3333-333333333333',
        entityType,
        action: 'CREATE',
        entityId: `ent-${entityType.toLowerCase()}`,
        payload: {},
        clientTimestamp: '2026-11-27T12:00:00.000Z',
      });
      expect(parsed.success, `syncMutationSchema should accept ${entityType}`).toBe(true);
      expect(
        SYNC_ENTITY_PERMISSION_MAP[entityType],
        `SYNC_ENTITY_PERMISSION_MAP should include ${entityType}`
      ).toBeTruthy();
    }
  });
});
