import { describe, it, expect } from 'vitest';
import {
  createProductSchema,
  unifiedStockLogSchema,
  updateStockMovementSchema,
} from '../../src/modules/inventory/inventory.schemas.js';
import { updateCompanySettingsSchema } from '../../src/modules/auth/auth.schemas.js';

describe('Inventory & Accounting V1.0.1 Schema Controls', () => {
  it('accepts unified NEW_PRODUCT stock log with split payment, inline supplier, reminder date, and bounded attachment', () => {
    const parsed = unifiedStockLogSchema.parse({
      mode: 'NEW_PRODUCT',
      name: 'Bahraini Dates Box 1kg',
      sku: 'PR-001',
      purchaseCost: 2.5,
      sellingPrice: 5.0,
      initialStock: 10,
      remindAt: '2026-12-01',
      inlineSupplier: {
        name: 'Muharraq Foods W.L.L.',
        phone: '+973 17330000',
      },
      paymentMethod: 'SPLIT',
      cashAmount: 10.0,
      bankAmount: 15.0,
      referenceId: 'INV-8891',
      receiptFileName: 'bill.png',
      receiptFileData: 'data:image/png;base64,iVBORw0KGgo=',
    });

    expect(parsed.mode).toBe('NEW_PRODUCT');
    if (parsed.mode === 'NEW_PRODUCT') {
      expect(parsed.paymentMethod).toBe('SPLIT');
      expect(parsed.remindAt).toBe('2026-12-01');
    }
  });

  it('rejects oversized receipt attachments exceeding DoS limit (~500 KB / 750k chars)', () => {
    const oversized = 'A'.repeat(750_001);
    const result = createProductSchema.safeParse({
      name: 'Heavy Upload Test',
      sku: 'PR-002',
      purchaseCost: 1,
      sellingPrice: 2,
      receiptFileData: oversized,
    });
    expect(result.success).toBe(false);
  });

  it('validates company configurable skuPrefix (2-6 uppercase letters)', () => {
    expect(updateCompanySettingsSchema.parse({ skuPrefix: 'item' }).skuPrefix).toBe('ITEM');
    expect(updateCompanySettingsSchema.safeParse({ skuPrefix: '123' }).success).toBe(false);
    expect(updateCompanySettingsSchema.safeParse({ skuPrefix: 'TOOLONGPREFIX' }).success).toBe(false);
  });

  it('accepts partial stock movement edit payload', () => {
    const res = updateStockMovementSchema.parse({
      quantity: 12,
      costPerUnit: 3.25,
      paymentMethod: 'BANK',
      reasonNote: 'Updated invoice unit price',
    });
    expect(res.paymentMethod).toBe('BANK');
  });
});
