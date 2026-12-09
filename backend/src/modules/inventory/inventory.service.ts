import { Prisma } from '@prisma/client';
import Decimal from 'decimal.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, ConflictError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned, clampPagination } from '../../core/security/security.middleware.js';
import { JournalService } from '../accounting/journal.service.js';
import { PurchasesService } from '../purchases/purchases.service.js';
import { PartiesService } from '../parties/parties.service.js';
import { ensureDamagedWriteOffAccountInTx } from '../../core/constants/bahrain-accounts.constant.js';
import { JournalLineDraft } from '../transactions/transaction.types.js';
import {
  CreateCategoryInput,
  CreateProductInput,
  CreateSupplierInput,
  PurchaseReceiptInput,
  StockAdjustmentInput,
  UnifiedStockLogInput,
  UpdateProductInput,
  UpdateStockMovementInput,
  UpdateSupplierInput,
} from './inventory.schemas.js';

type PaymentMethod = 'CASH' | 'BANK' | 'SPLIT' | 'CREDIT';

interface PaymentBreakdown {
  cash: Decimal;
  bank: Decimal;
  credit: Decimal;
}

const MAX_MOVEMENT_INCLUDES = {
  product: {
    select: { id: true, name: true, sku: true, unit: true, remindAt: true },
  },
  supplier: {
    select: {
      id: true,
      name: true,
      contactPerson: true,
      email: true,
      phone: true,
      vatNumber: true,
      address: true,
    },
  },
  journalEntry: {
    select: { id: true, entryNumber: true, status: true },
  },
  createdBy: {
    select: { id: true, fullName: true, email: true },
  },
} as const;

export class InventoryService {
  private static escapeRegex(value: string): string {
    return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  }

  /**
   * Enforce company-configured SKU format (default `PR-XXX`, e.g. `PR-001`).
   */
  private static async assertSkuMatchesCompanyFormat(
    companyId: string,
    rawSku: string,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string> {
    const normalized = rawSku.trim().toUpperCase();
    const company = await tx.company.findUnique({
      where: { id: companyId },
      select: { skuPrefix: true },
    });
    const prefix = (company?.skuPrefix || 'PR').trim().toUpperCase();
    const pattern = new RegExp(`^${this.escapeRegex(prefix)}-\\d{3,}$`);

    if (!pattern.test(normalized)) {
      throw new BadRequestError(
        `SKU '${normalized}' must follow format ${prefix}-XXX (for example ${prefix}-001).`
      );
    }
    return normalized;
  }

  /**
   * Validate and round cash / bank / AP credit payment breakdown against total cost.
   */
  private static resolvePaymentBreakdown(
    totalCost: Decimal,
    method: PaymentMethod,
    cashAmount?: number,
    bankAmount?: number
  ): PaymentBreakdown {
    const zero = new Decimal(0);
    if (totalCost.lte(0)) {
      return { cash: zero, bank: zero, credit: zero };
    }

    if (method === 'CASH') {
      return { cash: totalCost, bank: zero, credit: zero };
    }
    if (method === 'BANK') {
      return { cash: zero, bank: totalCost, credit: zero };
    }
    if (method === 'CREDIT') {
      return { cash: zero, bank: zero, credit: totalCost };
    }

    // SPLIT: Cash + Bank must equal totalCost exactly in BHD (3 decimals)
    const cash = BHDDecimal.roundBHD(cashAmount ?? 0);
    const bank = BHDDecimal.roundBHD(bankAmount ?? 0);
    if (cash.lt(0) || bank.lt(0)) {
      throw new BadRequestError('Split cash and bank amounts cannot be negative.');
    }
    const diff = cash.add(bank).sub(totalCost).abs();
    if (diff.gt(new Decimal('0.001'))) {
      throw new BadRequestError(
        `Split payment (${cash.toFixed(3)} Cash + ${bank.toFixed(3)} Bank) must equal total cost (${totalCost.toFixed(3)} BHD).`
      );
    }

    return { cash, bank, credit: zero };
  }

  /**
   * Build balanced double-entry journal lines for inventory inflows or adjustments.
   */
  private static buildStockJournalLines(params: {
    direction: 'PURCHASE_IN' | 'ADJUST_IN' | 'ADJUST_OUT';
    totalCost: Decimal;
    productName: string;
    sku: string;
    paymentMethod: PaymentMethod;
    breakdown: PaymentBreakdown;
    partyId?: string;
    partyLedgerId?: string;
  }): JournalLineDraft[] {
    const { direction, totalCost, productName, sku, paymentMethod, breakdown, partyId, partyLedgerId } = params;
    if (totalCost.lte(0)) return [];

    const itemLabel = `${sku} (${productName})`;

    if (direction === 'ADJUST_IN') {
      return [
        {
          accountCode: '1300',
          debit: totalCost,
          credit: new Decimal(0),
          description: `Inventory upward adjustment: ${itemLabel}`,
        },
        {
          accountCode: '5010',
          debit: new Decimal(0),
          credit: totalCost,
          description: `Inventory valuation recovery: ${itemLabel}`,
        },
      ];
    }

    if (direction === 'ADJUST_OUT') {
      return [
        {
          accountCode: '5020',
          debit: totalCost,
          credit: new Decimal(0),
          description: `Inventory write-off / damage: ${itemLabel}`,
        },
        {
          accountCode: '1300',
          debit: new Decimal(0),
          credit: totalCost,
          description: `Merchandise inventory reduction: ${itemLabel}`,
        },
      ];
    }

    // PURCHASE_IN: DR Merchandise Inventory (1300), CR Cash (1010) / Bank (1020) / AP (2010)
    const lines: JournalLineDraft[] = [
      {
        accountCode: '1300',
        debit: totalCost,
        credit: new Decimal(0),
        description: `Stock purchase intake: ${itemLabel}`,
      },
    ];

    if (paymentMethod === 'SPLIT') {
      if (breakdown.cash.gt(0)) {
        lines.push({
          accountCode: '1010',
          debit: new Decimal(0),
          credit: breakdown.cash,
          description: `Cash paid for stock (${itemLabel})`,
        });
      }
      if (breakdown.bank.gt(0)) {
        lines.push({
          accountCode: '1020',
          debit: new Decimal(0),
          credit: breakdown.bank,
          description: `Bank transfer paid for stock (${itemLabel})`,
        });
      }
      return lines;
    }

    const creditAccount =
      paymentMethod === 'BANK' ? '1020' : paymentMethod === 'CREDIT' ? '2010' : '1010';
    const creditLabel =
      paymentMethod === 'BANK'
        ? 'Bank payment'
        : paymentMethod === 'CREDIT'
          ? 'Supplier payable (credit)'
          : 'Cash payment';

    lines.push({
      accountCode: creditAccount,
      debit: new Decimal(0),
      credit: totalCost,
      description: `${creditLabel} for ${itemLabel}`,
      ...(creditAccount === '2010' && partyId ? { partyId, partyLedgerId } : {}),
    });

    return lines;
  }

  private static async resolveOrCreateCategory(
    companyId: string,
    categoryId?: string | null,
    categoryName?: string,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string | null> {
    if (categoryId) {
      await assertTenantOwned(
        tx.productCategory.findFirst({ where: { id: categoryId, companyId } }),
        'Product Category',
        categoryId
      );
      return categoryId;
    }
    const cleaned = categoryName?.trim();
    if (!cleaned) return null;

    const existing = await tx.productCategory.findFirst({
      where: { companyId, name: { equals: cleaned, mode: 'insensitive' } },
    });
    if (existing) return existing.id;

    const created = await tx.productCategory.create({
      data: { companyId, name: cleaned },
    });
    return created.id;
  }

  private static async resolveOrCreateSupplier(
    companyId: string,
    supplierId?: string | null,
    inlineSupplier?: CreateSupplierInput,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string | null> {
    if (supplierId) {
      await assertTenantOwned(
        tx.supplier.findFirst({ where: { id: supplierId, companyId } }),
        'Supplier',
        supplierId
      );
      return supplierId;
    }

    const name = inlineSupplier?.name?.trim();
    if (!name) return null;

    const existing = await tx.supplier.findFirst({
      where: { companyId, name: { equals: name, mode: 'insensitive' } },
    });
    if (existing) {
      // Update any newly filled optional supplier details without overwriting existing data unnecessarily
      const updated = await tx.supplier.update({
        where: { id: existing.id },
        data: {
          ...(inlineSupplier?.contactPerson ? { contactPerson: inlineSupplier.contactPerson } : {}),
          ...(inlineSupplier?.phone ? { phone: inlineSupplier.phone } : {}),
          ...(inlineSupplier?.email ? { email: inlineSupplier.email } : {}),
          ...(inlineSupplier?.vatNumber ? { vatNumber: inlineSupplier.vatNumber } : {}),
          ...(inlineSupplier?.address ? { address: inlineSupplier.address } : {}),
        },
      });
      await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, updated.id);
      return updated.id;
    }

    const created = await tx.supplier.create({
      data: {
        companyId,
        name,
        contactPerson: inlineSupplier?.contactPerson || undefined,
        email: inlineSupplier?.email || undefined,
        phone: inlineSupplier?.phone || undefined,
        vatNumber: inlineSupplier?.vatNumber || undefined,
        address: inlineSupplier?.address || undefined,
      },
    });
    await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, created.id);
    return created.id;
  }

  private static parseOptionalDate(value?: string | null): Date | null | undefined {
    if (value === undefined) return undefined;
    if (value === null || value.trim() === '') return null;
    const parsed = new Date(value);
    if (Number.isNaN(parsed.getTime())) {
      throw new BadRequestError('Invalid Date to Remind value.');
    }
    return parsed;
  }

  private static formatProduct(p: {
    id: string;
    name: string;
    sku: string;
    barcode: string | null;
    categoryId: string | null;
    category?: { id: string; name: string } | null;
    unit: string;
    purchaseCost: Prisma.Decimal | number | string;
    sellingPrice: Prisma.Decimal | number | string;
    stockQuantity: Prisma.Decimal | number | string;
    reorderThreshold: Prisma.Decimal | number | string;
    taxRate: Prisma.Decimal | number | string;
    remindAt: Date | null;
    isActive: boolean;
  }) {
    const stock = new Decimal(p.stockQuantity.toString());
    const cost = new Decimal(p.purchaseCost.toString());
    const threshold = new Decimal(p.reorderThreshold.toString());

    const nowEndOfDay = new Date();
    nowEndOfDay.setUTCHours(23, 59, 59, 999);
    const isReminderDue = Boolean(p.remindAt && p.remindAt.getTime() <= nowEndOfDay.getTime());

    return {
      id: p.id,
      name: p.name,
      sku: p.sku,
      barcode: p.barcode,
      category: p.category?.name || 'Uncategorized',
      categoryId: p.categoryId,
      unit: p.unit,
      purchaseCost: cost.toNumber(),
      sellingPrice: new Decimal(p.sellingPrice.toString()).toNumber(),
      stockQuantity: stock.toNumber(),
      reorderThreshold: threshold.toNumber(),
      taxRate: new Decimal(p.taxRate.toString()).toNumber(),
      remindAt: p.remindAt ? p.remindAt.toISOString().split('T')[0] : null,
      isReminderDue,
      isLowStock: stock.lessThanOrEqualTo(threshold),
      totalValuation: BHDDecimal.roundBHD(stock.mul(cost)).toNumber(),
      isActive: p.isActive,
    };
  }

  static formatMovement(m: {
    id: string;
    companyId: string;
    productId: string;
    movementType: string;
    quantity: Prisma.Decimal | number | string;
    costPerUnit: Prisma.Decimal | number | string;
    totalCost: Prisma.Decimal | number | string;
    paymentMethod: string | null;
    cashAmount: Prisma.Decimal | number | string | null;
    bankAmount: Prisma.Decimal | number | string | null;
    creditAmount: Prisma.Decimal | number | string | null;
    referenceId: string | null;
    supplierId: string | null;
    journalEntryId: string | null;
    receiptFileName: string | null;
    note: string | null;
    createdById: string;
    timestamp: Date;
    product: { id: string; name: string; sku: string; unit: string; remindAt?: Date | null };
    supplier: {
      id: string;
      name: string;
      contactPerson: string | null;
      email: string | null;
      phone: string | null;
      vatNumber: string | null;
      address: string | null;
    } | null;
    journalEntry?: { id: string; entryNumber: string; status: string } | null;
    createdBy: { id: string; fullName: string; email: string };
  }) {
    return {
      id: m.id,
      companyId: m.companyId,
      productId: m.productId,
      movementType: m.movementType,
      quantity: new Decimal(m.quantity.toString()).toNumber(),
      costPerUnit: new Decimal(m.costPerUnit.toString()).toNumber(),
      totalCost: new Decimal(m.totalCost.toString()).toNumber(),
      paymentMethod: m.paymentMethod ?? 'CASH',
      cashAmount: m.cashAmount !== null ? new Decimal(m.cashAmount.toString()).toNumber() : 0,
      bankAmount: m.bankAmount !== null ? new Decimal(m.bankAmount.toString()).toNumber() : 0,
      creditAmount: m.creditAmount !== null ? new Decimal(m.creditAmount.toString()).toNumber() : 0,
      referenceId: m.referenceId,
      supplierId: m.supplierId,
      journalEntryId: m.journalEntryId,
      journalEntryNumber: m.journalEntry?.entryNumber ?? null,
      receiptFileName: m.receiptFileName,
      hasReceipt: Boolean(m.receiptFileName),
      note: m.note,
      createdById: m.createdById,
      timestamp: m.timestamp.toISOString(),
      product: m.product,
      supplier: m.supplier,
      journalEntry: m.journalEntry ?? null,
      createdBy: m.createdBy,
    };
  }

  /**
   * List all products with stock status, reminder date, and valuation.
   */
  static async listProducts(
    companyId: string,
    search?: string,
    categoryId?: string,
    archivedOnly = false
  ) {
    const products = await rawPrisma.product.findMany({
      where: {
        companyId,
        isActive: archivedOnly ? false : true,
        ...(categoryId ? { categoryId } : {}),
        ...(search
          ? {
              OR: [
                { name: { contains: search, mode: 'insensitive' } },
                { sku: { contains: search, mode: 'insensitive' } },
                { barcode: { contains: search, mode: 'insensitive' } },
              ],
            }
          : {}),
      },
      include: {
        category: {
          select: { id: true, name: true },
        },
      },
      orderBy: { name: 'asc' },
    });

    return products.map((p) => this.formatProduct(p));
  }

  /**
   * Instant lookup by barcode or SKU (optimized for POS barcode scanners).
   */
  static async lookupBarcode(companyId: string, code: string) {
    const product = await rawPrisma.product.findFirst({
      where: {
        companyId,
        isActive: true,
        OR: [{ barcode: code }, { sku: code.toUpperCase() }],
      },
      include: {
        category: true,
      },
    });

    if (!product) {
      throw new NotFoundError('Product with barcode or SKU', code);
    }

    return this.formatProduct(product);
  }

  /**
   * Create a new product and, when initialStock > 0, record its stock movement + double-entry journal.
   */
  static async createProduct(
    companyId: string,
    userId: string,
    input: CreateProductInput & { id?: string }
  ) {
    await this.assertSkuMatchesCompanyFormat(companyId, input.sku, rawPrisma);
    if (input.categoryId) {
      await assertTenantOwned(
        rawPrisma.productCategory.findFirst({ where: { id: input.categoryId, companyId } }),
        'Product Category',
        input.categoryId
      );
    }
    if (input.id) {
      const idTaken = await rawPrisma.product.findUnique({ where: { id: input.id } });
      if (idTaken) {
        throw new ConflictError('Product ID already exists.');
      }
    }
    return rawPrisma.$transaction(async (tx) => {
      return this.createProductInTx(tx, companyId, userId, input);
    });
  }

  private static async createProductInTx(
    tx: Prisma.TransactionClient,
    companyId: string,
    userId: string,
    input: CreateProductInput & { id?: string }
  ) {
    const normalizedSku = await this.assertSkuMatchesCompanyFormat(companyId, input.sku, tx);

    const existing = await tx.product.findUnique({
      where: { companyId_sku: { companyId, sku: normalizedSku } },
    });
    if (existing) {
      throw new ConflictError(`A product with SKU '${normalizedSku}' already exists.`);
    }

    if (input.barcode) {
      const existingBarcode = await tx.product.findFirst({
        where: { companyId, barcode: input.barcode },
      });
      if (existingBarcode) {
        throw new ConflictError(`A product with barcode '${input.barcode}' already exists.`);
      }
    }

    const resolvedCategoryId = await this.resolveOrCreateCategory(
      companyId,
      input.categoryId,
      input.categoryName,
      tx
    );
    const resolvedSupplierId = await this.resolveOrCreateSupplier(
      companyId,
      input.supplierId,
      input.inlineSupplier,
      tx
    );

    const cost = BHDDecimal.roundBHD(input.purchaseCost);
    const price = BHDDecimal.roundBHD(input.sellingPrice);
    const initialQty = new Decimal(input.initialStock);
    const discount = BHDDecimal.roundBHD(input.discountAmount ?? 0);
    const grossCost = BHDDecimal.roundBHD(initialQty.mul(cost));
    const totalCost = Decimal.max(0, grossCost.sub(discount));
    const effectiveCost = initialQty.gt(0) && totalCost.gt(0) ? totalCost.div(initialQty) : cost;
    const paymentMethod: PaymentMethod = input.paymentMethod ?? 'CASH';
    const breakdown = this.resolvePaymentBreakdown(
      totalCost,
      paymentMethod,
      input.cashAmount,
      input.bankAmount
    );

    const product = await tx.product.create({
      data: {
        ...(input.id ? { id: input.id } : {}),
        companyId,
        name: input.name,
        description: input.description || undefined,
        sku: normalizedSku,
        barcode: input.barcode || undefined,
        categoryId: resolvedCategoryId ?? undefined,
        unit: input.unit,
        purchaseCost: BHDDecimal.roundBHD(effectiveCost).toNumber(),
        sellingPrice: price.toNumber(),
        stockQuantity: initialQty.toNumber(),
        reorderThreshold: input.reorderThreshold,
        taxRate: input.taxRate,
        remindAt: this.parseOptionalDate(input.remindAt) ?? undefined,
      },
      include: {
        category: { select: { id: true, name: true } },
      },
    });

    let movement = null;
    let purchaseBill = null;
    if (initialQty.greaterThan(0)) {
      let journalEntryId: string | undefined;
      if (totalCost.gt(0)) {
        const partyCtx = resolvedSupplierId && paymentMethod === 'CREDIT'
          ? await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, resolvedSupplierId)
          : null;
        const lines = this.buildStockJournalLines({
          direction: 'PURCHASE_IN',
          totalCost,
          productName: product.name,
          sku: product.sku,
          paymentMethod,
          breakdown,
          partyId: partyCtx?.partyId,
          partyLedgerId: partyCtx?.partyLedgerId,
        });
        const je = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `Initial stock intake: ${initialQty.toString()} ${product.unit} x ${product.sku} (${paymentMethod})`,
            referenceType: 'INVENTORY',
            referenceId: product.id,
            lines,
          },
          tx
        );
        journalEntryId = je.id;

        purchaseBill = await this.createLinkedPurchaseBillInTx(tx, {
          companyId,
          userId,
          supplierId: resolvedSupplierId,
          productId: product.id,
          description: `${product.name} (${product.sku})`,
          quantity: initialQty,
          unitCost: cost,
          totalCost,
          paymentMethod,
          breakdown,
          journalEntryId,
          referenceId: input.referenceId || 'Opening Stock',
          note: input.note,
        });
      }

      const createdMovement = await tx.stockMovement.create({
        data: {
          companyId,
          productId: product.id,
          movementType: 'PURCHASE_RECEIPT',
          quantity: initialQty.toNumber(),
          costPerUnit: cost.toNumber(),
          totalCost: totalCost.toNumber(),
          paymentMethod,
          cashAmount: breakdown.cash.toNumber(),
          bankAmount: breakdown.bank.toNumber(),
          creditAmount: breakdown.credit.toNumber(),
          referenceId: purchaseBill?.billNumber || input.referenceId || 'Opening Stock',
          supplierId: resolvedSupplierId ?? purchaseBill?.supplierId ?? undefined,
          journalEntryId,
          receiptFileName: input.receiptFileName ?? undefined,
          receiptFileData: input.receiptFileData ?? undefined,
          note: input.note ?? undefined,
          createdById: userId,
        },
        include: MAX_MOVEMENT_INCLUDES,
      });

      movement = this.formatMovement(createdMovement);
    }

    return {
      product: this.formatProduct(product),
      movement,
      purchaseBill,
    };
  }

  /**
   * Update an existing product's catalog details and optional reorder reminder date.
   */
  static async updateProduct(companyId: string, productId: string, input: UpdateProductInput) {
    const product = await rawPrisma.product.findFirst({
      where: { id: productId, companyId },
    });

    if (!product) {
      throw new NotFoundError('Product', productId);
    }

    let nextSku: string | undefined;
    if (input.sku !== undefined && input.sku.trim().toUpperCase() !== product.sku) {
      nextSku = await this.assertSkuMatchesCompanyFormat(companyId, input.sku);
      const conflict = await rawPrisma.product.findUnique({
        where: { companyId_sku: { companyId, sku: nextSku } },
      });
      if (conflict && conflict.id !== productId) {
        throw new ConflictError(`A product with SKU '${nextSku}' already exists.`);
      }
    }

    if (input.categoryId) {
      await assertTenantOwned(
        rawPrisma.productCategory.findFirst({ where: { id: input.categoryId, companyId } }),
        'Product Category',
        input.categoryId
      );
    }

    const updated = await rawPrisma.product.update({
      where: { id: productId },
      data: {
        ...(input.name !== undefined ? { name: input.name } : {}),
        ...(input.description !== undefined ? { description: input.description } : {}),
        ...(nextSku !== undefined ? { sku: nextSku } : {}),
        ...(input.barcode !== undefined ? { barcode: input.barcode } : {}),
        ...(input.categoryId !== undefined ? { categoryId: input.categoryId } : {}),
        ...(input.unit !== undefined ? { unit: input.unit } : {}),
        ...(input.purchaseCost !== undefined
          ? { purchaseCost: BHDDecimal.roundBHD(input.purchaseCost).toNumber() }
          : {}),
        ...(input.sellingPrice !== undefined
          ? { sellingPrice: BHDDecimal.roundBHD(input.sellingPrice).toNumber() }
          : {}),
        ...(input.reorderThreshold !== undefined ? { reorderThreshold: input.reorderThreshold } : {}),
        ...(input.taxRate !== undefined ? { taxRate: input.taxRate } : {}),
        ...(input.remindAt !== undefined ? { remindAt: this.parseOptionalDate(input.remindAt) } : {}),
        ...(input.isActive !== undefined ? { isActive: input.isActive } : {}),
      },
      include: {
        category: { select: { id: true, name: true } },
      },
    });

    return this.formatProduct(updated);
  }

  /**
   * Record goods received / stock purchase with Moving Weighted Average Cost (AVCO)
   * AND balanced double-entry accounting (DR 1300 Inventory, CR 1010 Cash / 1020 Bank / 2010 AP).
   */
  static async recordPurchaseReceipt(
    companyId: string,
    userId: string,
    input: PurchaseReceiptInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      return this.recordPurchaseReceiptInTx(tx, companyId, userId, input);
    });
  }

  private static async recordPurchaseReceiptInTx(
    tx: Prisma.TransactionClient,
    companyId: string,
    userId: string,
    input: PurchaseReceiptInput
  ) {
    const product = await tx.product.findFirst({
      where: { id: input.productId, companyId },
      include: { category: { select: { id: true, name: true } } },
    });

    if (!product) {
      throw new NotFoundError('Product', input.productId);
    }

    const resolvedSupplierId = await this.resolveOrCreateSupplier(
      companyId,
      input.supplierId,
      input.inlineSupplier,
      tx
    );

    const currentQty = new Decimal(product.stockQuantity.toString());
    const currentCost = new Decimal(product.purchaseCost.toString());
    const receivedQty = new Decimal(input.quantityReceived);
    const purchaseCost = BHDDecimal.roundBHD(input.unitCost);
    const discount = BHDDecimal.roundBHD(input.discountAmount ?? 0);
    const grossCost = BHDDecimal.roundBHD(receivedQty.mul(purchaseCost));
    const movementTotalCost = Decimal.max(0, grossCost.sub(discount));
    const effectivePurchaseCost = receivedQty.gt(0) && movementTotalCost.gt(0) ? movementTotalCost.div(receivedQty) : purchaseCost;

    const newAVCO = BHDDecimal.calculateNewAVCO(currentQty, currentCost, receivedQty, effectivePurchaseCost);
    const newTotalQty = currentQty.add(receivedQty);
    const paymentMethod: PaymentMethod = input.paymentMethod ?? 'CASH';
    const breakdown = this.resolvePaymentBreakdown(
      movementTotalCost,
      paymentMethod,
      input.cashAmount,
      input.bankAmount
    );

    const updatedProduct = await tx.product.update({
      where: { id: product.id },
      data: {
        stockQuantity: newTotalQty.toNumber(),
        purchaseCost: newAVCO.toNumber(),
        ...(input.remindAt !== undefined ? { remindAt: this.parseOptionalDate(input.remindAt) } : {}),
      },
      include: { category: { select: { id: true, name: true } } },
    });

    let journalEntryId: string | undefined;
    let purchaseBill = null;
    if (movementTotalCost.gt(0)) {
      const partyCtx = resolvedSupplierId && paymentMethod === 'CREDIT'
        ? await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, resolvedSupplierId)
        : null;
      const lines = this.buildStockJournalLines({
        direction: 'PURCHASE_IN',
        totalCost: movementTotalCost,
        productName: product.name,
        sku: product.sku,
        paymentMethod,
        breakdown,
        partyId: partyCtx?.partyId,
        partyLedgerId: partyCtx?.partyLedgerId,
      });
      const je = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Stock receipt: +${receivedQty.toString()} ${product.unit} x ${product.sku} (${paymentMethod})`,
          referenceType: 'INVENTORY',
          referenceId: product.id,
          lines,
        },
        tx
      );
      journalEntryId = je.id;

      purchaseBill = await this.createLinkedPurchaseBillInTx(tx, {
        companyId,
        userId,
        supplierId: resolvedSupplierId,
        productId: product.id,
        description: `${product.name} (${product.sku})`,
        quantity: receivedQty,
        unitCost: purchaseCost,
        totalCost: movementTotalCost,
        paymentMethod,
        breakdown,
        journalEntryId,
        referenceId: input.referenceId,
        note: input.note,
      });
    }

    const createdMovement = await tx.stockMovement.create({
      data: {
        companyId,
        productId: product.id,
        movementType: 'PURCHASE_RECEIPT',
        quantity: receivedQty.toNumber(),
        costPerUnit: purchaseCost.toNumber(),
        totalCost: movementTotalCost.toNumber(),
        paymentMethod,
        cashAmount: breakdown.cash.toNumber(),
        bankAmount: breakdown.bank.toNumber(),
        creditAmount: breakdown.credit.toNumber(),
        referenceId: purchaseBill?.billNumber || input.referenceId || undefined,
        supplierId: resolvedSupplierId ?? purchaseBill?.supplierId ?? undefined,
        journalEntryId,
        receiptFileName: input.receiptFileName ?? undefined,
        receiptFileData: input.receiptFileData ?? undefined,
        note: input.note ?? undefined,
        createdById: userId,
      },
      include: MAX_MOVEMENT_INCLUDES,
    });

    return {
      product: {
        ...this.formatProduct(updatedProduct),
        previousStock: currentQty.toNumber(),
        newStock: newTotalQty.toNumber(),
        previousCost: currentCost.toNumber(),
        newCostAVCO: newAVCO.toNumber(),
      },
      movement: this.formatMovement(createdMovement),
      purchaseBill,
    };
  }

  /**
   * Automatically creates a linked PurchaseBill for stock purchase movements so
   * Inventory intakes appear in Purchases without double-posting the ledger.
   */
  private static async createLinkedPurchaseBillInTx(
    tx: Prisma.TransactionClient,
    params: {
      companyId: string;
      userId: string;
      supplierId: string | null;
      productId: string;
      description: string;
      quantity: Decimal;
      unitCost: Decimal;
      totalCost: Decimal;
      paymentMethod: PaymentMethod;
      breakdown: PaymentBreakdown;
      journalEntryId: string;
      referenceId?: string;
      note?: string;
    }
  ) {
    let targetSupplierId = params.supplierId;
    if (!targetSupplierId) {
      const existingDefault = await tx.supplier.findFirst({
        where: { companyId: params.companyId, name: 'General Stock Supplier' },
        select: { id: true },
      });
      if (existingDefault) {
        targetSupplierId = existingDefault.id;
      } else {
        const createdSup = await tx.supplier.create({
          data: {
            companyId: params.companyId,
            name: 'General Stock Supplier',
            contactPerson: 'Walk-in / Direct Purchase',
          },
          select: { id: true },
        });
        targetSupplierId = createdSup.id;
      }
    }

    const billNumber = await PurchasesService.getNextBillNumber(params.companyId, tx);
    const paidDec = BHDDecimal.roundBHD(params.breakdown.cash.add(params.breakdown.bank));
    const isFullyPaid = params.breakdown.credit.lte(0) && paidDec.gte(params.totalCost);
    const billStatus = isFullyPaid ? 'PAID' : 'PENDING';
    const paymentSource =
      params.paymentMethod === 'CREDIT'
        ? 'CREDIT'
        : params.paymentMethod === 'BANK'
          ? 'BANK'
          : params.paymentMethod === 'CASH'
            ? 'CASH'
            : params.breakdown.cash.gte(params.breakdown.bank)
              ? 'CASH'
              : 'BANK';

    const noteParts = [
      'Auto-linked from Inventory Stock Purchase',
      ifRef(params.referenceId),
      params.paymentMethod === 'SPLIT'
        ? `Split (Cash: ${params.breakdown.cash.toFixed(3)}, Bank: ${params.breakdown.bank.toFixed(3)})`
        : null,
      params.note?.trim() ? params.note.trim() : null,
    ].filter(Boolean);

    function ifRef(ref?: string) {
      return ref && ref.trim().length > 0 ? `Ref: ${ref.trim()}` : null;
    }

    const now = new Date();
    const dueDate = isFullyPaid ? now : new Date(now.getTime() + 30 * 24 * 60 * 60 * 1000);

    return tx.purchaseBill.create({
      data: {
        companyId: params.companyId,
        billNumber,
        supplierId: targetSupplierId,
        billDate: now,
        dueDate,
        subtotal: params.totalCost.toNumber(),
        taxAmount: 0,
        totalAmount: params.totalCost.toNumber(),
        paidAmount: paidDec.toNumber(),
        status: billStatus,
        paymentSource,
        journalEntryId: params.journalEntryId,
        createdById: params.userId,
        notes: noteParts.join(' • '),
        items: {
          create: [
            {
              productId: params.productId,
              description: params.description,
              quantity: params.quantity.toNumber(),
              unitCost: params.unitCost.toNumber(),
              taxRate: 0,
              taxAmount: 0,
              lineTotal: params.totalCost.toNumber(),
            },
          ],
        },
      },
      include: {
        supplier: true,
        items: true,
      },
    });
  }

  /**
   * Record manual stock adjustment or damaged stock disposal with double-entry ledger impact.
   */
  static async recordStockAdjustment(
    companyId: string,
    userId: string,
    input: StockAdjustmentInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      return this.recordStockAdjustmentInTx(tx, companyId, userId, input);
    });
  }

  private static async recordStockAdjustmentInTx(
    tx: Prisma.TransactionClient,
    companyId: string,
    userId: string,
    input: StockAdjustmentInput
  ) {
    const product = await tx.product.findFirst({
      where: { id: input.productId, companyId },
      include: { category: { select: { id: true, name: true } } },
    });

    if (!product) {
      throw new NotFoundError('Product', input.productId);
    }

    const currentQty = new Decimal(product.stockQuantity.toString());
    const newQty = new Decimal(input.newQuantity);
    const costPerUnit = new Decimal(product.purchaseCost.toString());
    const qtyDifference = newQty.sub(currentQty);
    const totalCost = BHDDecimal.roundBHD(qtyDifference.abs().mul(costPerUnit));

    const updatedProduct = await tx.product.update({
      where: { id: product.id },
      data: {
        stockQuantity: newQty.toNumber(),
      },
      include: { category: { select: { id: true, name: true } } },
    });

    let journalEntryId: string | undefined;
    if (totalCost.gt(0) && !qtyDifference.isZero()) {
      const direction = qtyDifference.gt(0) ? 'ADJUST_IN' : 'ADJUST_OUT';
      if (direction === 'ADJUST_OUT') {
        await ensureDamagedWriteOffAccountInTx(tx, companyId);
      }
      const lines = this.buildStockJournalLines({
        direction,
        totalCost,
        productName: product.name,
        sku: product.sku,
        paymentMethod: 'CASH',
        breakdown: { cash: new Decimal(0), bank: new Decimal(0), credit: new Decimal(0) },
      });
      const je = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Stock adjustment (${input.reason}): ${qtyDifference.gt(0) ? '+' : ''}${qtyDifference.toString()} ${product.unit} x ${product.sku}`,
          referenceType: 'INVENTORY',
          referenceId: product.id,
          lines,
        },
        tx
      );
      journalEntryId = je.id;
    }

    const createdMovement = await tx.stockMovement.create({
      data: {
        companyId,
        productId: product.id,
        movementType: input.reason,
        quantity: qtyDifference.toNumber(),
        costPerUnit: costPerUnit.toNumber(),
        totalCost: totalCost.toNumber(),
        referenceId: input.referenceId || undefined,
        journalEntryId,
        receiptFileName: input.receiptFileName ?? undefined,
        receiptFileData: input.receiptFileData ?? undefined,
        note: input.note ?? undefined,
        createdById: userId,
      },
      include: MAX_MOVEMENT_INCLUDES,
    });

    return {
      productId: updatedProduct.id,
      name: updatedProduct.name,
      previousStock: currentQty.toNumber(),
      newStock: newQty.toNumber(),
      difference: qtyDifference.toNumber(),
      product: this.formatProduct(updatedProduct),
      movement: this.formatMovement(createdMovement),
    };
  }

  /**
   * Unified entry point used by the single `"Log Stock Movement"` workflow.
   */
  static async logUnifiedStockMovement(
    companyId: string,
    userId: string,
    input: UnifiedStockLogInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      if (input.mode === 'NEW_PRODUCT') {
        return this.createProductInTx(tx, companyId, userId, input);
      }

      if (input.movementType === 'PURCHASE_RECEIPT') {
        const qty = input.quantity ?? 0;
        if (qty <= 0) {
          throw new BadRequestError('Quantity received must be greater than 0.');
        }
        const product = await tx.product.findFirst({
          where: { id: input.productId, companyId },
          select: { purchaseCost: true },
        });
        if (!product) {
          throw new NotFoundError('Product', input.productId);
        }
        const unitCost = input.unitCost ?? new Decimal(product.purchaseCost.toString()).toNumber();
        return this.recordPurchaseReceiptInTx(tx, companyId, userId, {
          productId: input.productId,
          quantityReceived: qty,
          unitCost,
          supplierId: input.supplierId,
          inlineSupplier: input.inlineSupplier,
          referenceId: input.referenceId,
          paymentMethod: input.paymentMethod,
          discountAmount: input.discountAmount,
          cashAmount: input.cashAmount,
          bankAmount: input.bankAmount,
          remindAt: input.remindAt,
          receiptFileName: input.receiptFileName,
          receiptFileData: input.receiptFileData,
          note: input.note,
        });
      }

      // MANUAL_ADJUSTMENT / DAMAGE_LOSS: allow specifying exact newQuantity or signed quantity delta
      const existing = await tx.product.findFirst({
        where: { id: input.productId, companyId },
        select: { stockQuantity: true },
      });
      if (!existing) {
        throw new NotFoundError('Product', input.productId);
      }
      const currentQty = new Decimal(existing.stockQuantity.toString());
      const newQuantity =
        input.newQuantity !== undefined
          ? input.newQuantity
          : Math.max(
              0,
              input.movementType === 'DAMAGE_LOSS'
                ? currentQty.sub(input.quantity ?? 0).toNumber()
                : currentQty.add(input.quantity ?? 0).toNumber()
            );

      return this.recordStockAdjustmentInTx(tx, companyId, userId, {
        productId: input.productId,
        newQuantity,
        reason: input.movementType,
        referenceId: input.referenceId,
        note: input.note,
        receiptFileName: input.receiptFileName,
        receiptFileData: input.receiptFileData,
      });
    });
  }

  /**
   * Edit an existing stock movement safely: updates product stock, recalculates payment breakdown,
   * and updates the linked JournalEntry with full audit trail (no silent financial corruption).
   */
  static async editStockMovement(
    companyId: string,
    userId: string,
    movementId: string,
    input: UpdateStockMovementInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await tx.stockMovement.findFirst({
        where: { id: movementId, companyId },
        include: {
          product: true,
          journalEntry: {
            include: {
              lines: { include: { account: true } },
            },
          },
        },
      });

      if (!existing) {
        throw new NotFoundError('Stock Movement', movementId);
      }

      if (input.supplierId) {
        await assertTenantOwned(
          tx.supplier.findFirst({ where: { id: input.supplierId, companyId } }),
          'Supplier',
          input.supplierId
        );
      }

      const oldQty = new Decimal(existing.quantity.toString());
      const newQty = input.quantity !== undefined ? new Decimal(input.quantity) : oldQty;
      if (existing.movementType === 'PURCHASE_RECEIPT' && newQty.lte(0)) {
        throw new BadRequestError('Purchase receipt quantity must be greater than 0.');
      }

      const oldCost = new Decimal(existing.costPerUnit.toString());
      const newCost =
        input.costPerUnit !== undefined ? BHDDecimal.roundBHD(input.costPerUnit) : oldCost;
      const newTotalCost = BHDDecimal.roundBHD(newQty.abs().mul(newCost));

      const currentStock = new Decimal(existing.product.stockQuantity.toString());
      const nextStock = currentStock.sub(oldQty).add(newQty);
      if (nextStock.lt(0)) {
        throw new BadRequestError(
          `Cannot reduce quantity because stock for ${existing.product.sku} would drop below zero (${nextStock.toFixed(2)}).`
        );
      }

      const paymentMethod: PaymentMethod =
        input.paymentMethod ?? (existing.paymentMethod as PaymentMethod) ?? 'CASH';
      const breakdown = this.resolvePaymentBreakdown(
        newTotalCost,
        paymentMethod,
        input.cashAmount ?? (existing.cashAmount ? Number(existing.cashAmount) : undefined),
        input.bankAmount ?? (existing.bankAmount ? Number(existing.bankAmount) : undefined)
      );

      // Update product stock (and purchaseCost if receipt unit cost changed cleanly)
      const updatedProduct = await tx.product.update({
        where: { id: existing.productId },
        data: {
          stockQuantity: nextStock.toNumber(),
          ...(existing.movementType === 'PURCHASE_RECEIPT' && input.costPerUnit !== undefined
            ? { purchaseCost: newCost.toNumber() }
            : {}),
        },
        include: { category: { select: { id: true, name: true } } },
      });

      // Keep linked JournalEntry strictly synchronized with updated financial values
      let journalEntryId = existing.journalEntryId;
      if (existing.movementType !== 'POS_SALE') {
        const direction =
          existing.movementType === 'PURCHASE_RECEIPT'
            ? 'PURCHASE_IN'
            : newQty.gte(0)
              ? 'ADJUST_IN'
              : 'ADJUST_OUT';
        if (direction === 'ADJUST_OUT') {
          await ensureDamagedWriteOffAccountInTx(tx, companyId);
        }
        const lines = this.buildStockJournalLines({
          direction,
          totalCost: newTotalCost,
          productName: existing.product.name,
          sku: existing.product.sku,
          paymentMethod,
          breakdown,
        });

        if (existing.journalEntry && existing.journalEntry.status === 'POSTED' && lines.length > 0) {
          const accountCodes = Array.from(new Set(lines.map((l) => l.accountCode)));
          const accounts = await tx.account.findMany({
            where: { companyId, code: { in: accountCodes } },
          });
          const accountMap = new Map(accounts.map((a) => [a.code, a.id]));
          for (const code of accountCodes) {
            if (!accountMap.has(code)) {
              throw new NotFoundError(`Ledger Account '${code}'`);
            }
          }

          await tx.journalEditAudit.create({
            data: {
              journalEntryId: existing.journalEntry.id,
              editedById: userId,
              reasonNote: input.reasonNote || 'Stock movement edited',
              previousSnapshot: {
                description: existing.journalEntry.description,
                lines: existing.journalEntry.lines.map((l) => ({
                  accountCode: l.account.code,
                  debit: l.debit.toString(),
                  credit: l.credit.toString(),
                })),
              },
              newSnapshot: {
                description: `Updated stock movement: ${newQty.toString()} x ${existing.product.sku} (${paymentMethod})`,
                lines: lines.map((l) => ({
                  accountCode: l.accountCode,
                  debit: BHDDecimal.roundBHD(l.debit).toString(),
                  credit: BHDDecimal.roundBHD(l.credit).toString(),
                })),
              },
            },
          });

          await tx.journalLine.deleteMany({ where: { journalEntryId: existing.journalEntry.id } });
          await tx.journalEntry.update({
            where: { id: existing.journalEntry.id },
            data: {
              description: `Stock movement updated: ${newQty.toString()} x ${existing.product.sku} (${paymentMethod})`,
              lines: {
                create: lines.map((l) => ({
                  accountId: accountMap.get(l.accountCode)!,
                  debit: BHDDecimal.roundBHD(l.debit).toNumber(),
                  credit: BHDDecimal.roundBHD(l.credit).toNumber(),
                  description: l.description,
                })),
              },
            },
          });
        } else if (!existing.journalEntry && lines.length > 0) {
          const posted = await JournalService.postEntry(
            {
              companyId,
              userId,
              description: `Stock movement posted on edit: ${newQty.toString()} x ${existing.product.sku} (${paymentMethod})`,
              referenceType: 'INVENTORY',
              referenceId: existing.productId,
              lines,
            },
            tx
          );
          journalEntryId = posted.id;
        }
      }

      const updatedMovement = await tx.stockMovement.update({
        where: { id: existing.id },
        data: {
          quantity: newQty.toNumber(),
          costPerUnit: newCost.toNumber(),
          totalCost: newTotalCost.toNumber(),
          paymentMethod,
          cashAmount: breakdown.cash.toNumber(),
          bankAmount: breakdown.bank.toNumber(),
          creditAmount: breakdown.credit.toNumber(),
          ...(input.referenceId !== undefined ? { referenceId: input.referenceId } : {}),
          ...(input.supplierId !== undefined ? { supplierId: input.supplierId } : {}),
          ...(input.note !== undefined ? { note: input.note } : {}),
          ...(input.receiptFileName !== undefined ? { receiptFileName: input.receiptFileName } : {}),
          ...(input.receiptFileData !== undefined ? { receiptFileData: input.receiptFileData } : {}),
          journalEntryId,
        },
        include: MAX_MOVEMENT_INCLUDES,
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'STOCK_MOVEMENT_EDITED',
          entityType: 'StockMovement',
          entityId: existing.id,
          previousState: {
            quantity: oldQty.toNumber(),
            costPerUnit: oldCost.toNumber(),
            totalCost: Number(existing.totalCost),
            paymentMethod: existing.paymentMethod,
          },
          newState: {
            quantity: newQty.toNumber(),
            costPerUnit: newCost.toNumber(),
            totalCost: newTotalCost.toNumber(),
            paymentMethod,
            reasonNote: input.reasonNote,
          },
        },
      });

      return {
        product: this.formatProduct(updatedProduct),
        movement: this.formatMovement(updatedMovement),
      };
    });
  }

  /**
   * Delete a stock movement cleanly while reversing inventory stock and posting an IFRS-safe
   * compensating REVERSAL JournalEntry for its linked ledger entry inside one atomic transaction.
   */
  static async deleteStockMovement(
    companyId: string,
    userId: string,
    movementId: string,
    reason?: string
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await tx.stockMovement.findFirst({
        where: { id: movementId, companyId },
        include: {
          product: { include: { category: { select: { id: true, name: true } } } },
          journalEntry: {
            include: { lines: { include: { account: true } } },
          },
        },
      });

      if (!existing) {
        throw new NotFoundError('Stock Movement', movementId);
      }

      if (existing.movementType === 'POS_SALE') {
        throw new BadRequestError('POS Sale stock deductions must be voided/returned from Point of Sale.');
      }

      const movQty = new Decimal(existing.quantity.toString());
      const currentStock = new Decimal(existing.product.stockQuantity.toString());
      const restoredStock = currentStock.sub(movQty);

      if (restoredStock.lt(0)) {
        throw new BadRequestError(
          `Cannot delete this stock intake because ${existing.product.sku} stock would become negative (${restoredStock.toFixed(2)}).`
        );
      }

      const updatedProduct = await tx.product.update({
        where: { id: existing.productId },
        data: { stockQuantity: restoredStock.toNumber() },
        include: { category: { select: { id: true, name: true } } },
      });

      let reversalEntryNumber: string | null = null;
      if (
        existing.journalEntry &&
        existing.journalEntry.status === 'POSTED' &&
        !existing.journalEntry.reversalPairId
      ) {
        const reversingLines: JournalLineDraft[] = existing.journalEntry.lines.map((line) => ({
          accountCode: line.account.code,
          debit: new Decimal(line.credit.toString()),
          credit: new Decimal(line.debit.toString()),
          description: `Reversal of deleted stock log (${existing.product.sku})`,
        }));

        const reversalEntry = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `REVERSAL of ${existing.journalEntry.entryNumber} (Deleted Stock Movement for ${existing.product.sku})`,
            referenceType: 'REVERSAL',
            referenceId: existing.journalEntry.id,
            lines: reversingLines,
          },
          tx
        );
        reversalEntryNumber = reversalEntry.entryNumber;

        await tx.journalEntry.update({
          where: { id: existing.journalEntry.id },
          data: {
            status: 'REVERSED',
            reversedById: userId,
            reversalPairId: reversalEntry.id,
          },
        });
        await tx.journalEntry.update({
          where: { id: reversalEntry.id },
          data: { reversalPairId: existing.journalEntry.id },
        });
      }

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'STOCK_MOVEMENT_DELETED',
          entityType: 'StockMovement',
          entityId: existing.id,
          previousState: {
            productId: existing.productId,
            sku: existing.product.sku,
            quantity: movQty.toNumber(),
            totalCost: Number(existing.totalCost),
            paymentMethod: existing.paymentMethod,
            journalEntryId: existing.journalEntryId,
          },
          newState: {
            restoredStock: restoredStock.toNumber(),
            reversalEntryNumber,
            reason: reason || 'Deleted from Stock Movement History',
          },
        },
      });

      await tx.stockMovement.delete({
        where: { id: existing.id },
      });

      return {
        deletedId: existing.id,
        reversalEntryNumber,
        product: this.formatProduct(updatedProduct),
      };
    });
  }

  /**
   * Fetch attached receipt/bill image or PDF payload lazily on demand (keeps ledger list tiny & fast).
   */
  static async getMovementReceipt(companyId: string, movementId: string) {
    const movement = await rawPrisma.stockMovement.findFirst({
      where: { id: movementId, companyId },
      select: {
        id: true,
        referenceId: true,
        receiptFileName: true,
        receiptFileData: true,
      },
    });
    if (!movement) {
      throw new NotFoundError('Stock Movement', movementId);
    }
    return movement;
  }

  /**
   * Get all products currently at or below their reorder threshold.
   */
  static async getLowStockProducts(companyId: string) {
    const products = await rawPrisma.product.findMany({
      where: { companyId, isActive: true },
      include: { category: true },
      orderBy: { stockQuantity: 'asc' },
    });

    return products
      .filter((p) => {
        const stock = new Decimal(p.stockQuantity.toString());
        const threshold = new Decimal(p.reorderThreshold.toString());
        return stock.lessThanOrEqualTo(threshold);
      })
      .map((p) => ({
        id: p.id,
        name: p.name,
        sku: p.sku,
        category: p.category?.name || 'Uncategorized',
        currentStock: new Decimal(p.stockQuantity.toString()).toNumber(),
        reorderThreshold: new Decimal(p.reorderThreshold.toString()).toNumber(),
        unit: p.unit,
      }));
  }

  /**
   * List historical stock movements audit trail (excludes heavy base64 receiptFileData for speed).
   */
  static async listStockMovements(companyId: string, productId?: string, limit = 50, offset = 0) {
    const bounded = clampPagination(limit, offset);
    const [movements, total] = await Promise.all([
      rawPrisma.stockMovement.findMany({
        where: {
          companyId,
          ...(productId ? { productId } : {}),
        },
        select: {
          id: true,
          companyId: true,
          productId: true,
          movementType: true,
          quantity: true,
          costPerUnit: true,
          totalCost: true,
          paymentMethod: true,
          cashAmount: true,
          bankAmount: true,
          creditAmount: true,
          referenceId: true,
          supplierId: true,
          journalEntryId: true,
          receiptFileName: true,
          note: true,
          createdById: true,
          timestamp: true,
          ...MAX_MOVEMENT_INCLUDES,
        },
        orderBy: { timestamp: 'desc' },
        take: bounded.limit,
        skip: bounded.offset,
      }),
      rawPrisma.stockMovement.count({
        where: {
          companyId,
          ...(productId ? { productId } : {}),
        },
      }),
    ]);

    return {
      total,
      limit: bounded.limit,
      offset: bounded.offset,
      movements: movements.map((m) => this.formatMovement(m)),
    };
  }

  /**
   * Suppliers Management
   */
  static async listSuppliers(companyId: string) {
    return rawPrisma.supplier.findMany({
      where: { companyId },
      include: {
        _count: {
          select: { purchaseBills: true, expenses: true, stockMovements: true },
        },
      },
      orderBy: { name: 'asc' },
    });
  }

  static async getSupplierById(companyId: string, supplierId: string) {
    const supplier = await rawPrisma.supplier.findFirst({
      where: { id: supplierId, companyId },
      include: {
        purchaseBills: {
          take: 10,
          orderBy: { billDate: 'desc' },
        },
        stockMovements: {
          take: 10,
          orderBy: { timestamp: 'desc' },
          include: {
            product: { select: { name: true, sku: true } },
          },
        },
      },
    });

    if (!supplier) {
      throw new NotFoundError('Supplier', supplierId);
    }

    return supplier;
  }

  static async createSupplier(companyId: string, input: CreateSupplierInput & { id?: string }) {
    if (input.id) {
      const taken = await rawPrisma.supplier.findUnique({ where: { id: input.id } });
      if (taken) {
        throw new ConflictError('Supplier ID already exists.');
      }
    }
    return rawPrisma.$transaction(async (tx) => {
      const sup = await tx.supplier.create({
        data: {
          ...(input.id ? { id: input.id } : {}),
          companyId,
          name: input.name,
          contactPerson: input.contactPerson,
          email: input.email || undefined,
          phone: input.phone,
          vatNumber: input.vatNumber,
          address: input.address,
        },
      });
      await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, sup.id);
      return tx.supplier.findUniqueOrThrow({ where: { id: sup.id } });
    });
  }

  static async updateSupplier(companyId: string, supplierId: string, input: UpdateSupplierInput) {
    const supplier = await rawPrisma.supplier.findFirst({
      where: { id: supplierId, companyId },
    });

    if (!supplier) {
      throw new NotFoundError('Supplier', supplierId);
    }

    return rawPrisma.$transaction(async (tx) => {
      const updated = await tx.supplier.update({
        where: { id: supplierId },
        data: {
          ...(input.name ? { name: input.name } : {}),
          ...(input.contactPerson !== undefined ? { contactPerson: input.contactPerson } : {}),
          ...(input.email !== undefined ? { email: input.email || undefined } : {}),
          ...(input.phone !== undefined ? { phone: input.phone } : {}),
          ...(input.vatNumber !== undefined ? { vatNumber: input.vatNumber } : {}),
          ...(input.address !== undefined ? { address: input.address } : {}),
        },
      });
      if (updated.partyId) {
        await tx.party.update({
          where: { id: updated.partyId },
          data: {
            ...(input.name ? { name: input.name } : {}),
            ...(input.email !== undefined ? { email: input.email || null } : {}),
            ...(input.phone !== undefined ? { phone: input.phone || null } : {}),
            ...(input.vatNumber !== undefined ? { vatNumber: input.vatNumber || null } : {}),
            ...(input.address !== undefined ? { address: input.address || null } : {}),
          },
        });
      }
      await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, updated.id);
      return tx.supplier.findUniqueOrThrow({ where: { id: updated.id } });
    });
  }

  /**
   * Categories Management
   */
  static async createCategory(companyId: string, input: CreateCategoryInput & { id?: string }) {
    if (input.id) {
      const taken = await rawPrisma.productCategory.findUnique({ where: { id: input.id } });
      if (taken) {
        throw new ConflictError('Category ID already exists.');
      }
    }
    const existing = await rawPrisma.productCategory.findFirst({
      where: {
        companyId,
        name: { equals: input.name.trim(), mode: 'insensitive' },
      },
    });
    if (existing) {
      throw new ConflictError(`Category '${input.name.trim()}' already exists.`);
    }

    if (input.parentId) {
      await assertTenantOwned(
        rawPrisma.productCategory.findFirst({ where: { id: input.parentId, companyId } }),
        'Parent Category',
        input.parentId
      );
    }

    return rawPrisma.productCategory.create({
      data: {
        ...(input.id ? { id: input.id } : {}),
        companyId,
        name: input.name.trim(),
        parentId: input.parentId,
      },
    });
  }

  static async listCategories(companyId: string) {
    return rawPrisma.productCategory.findMany({
      where: { companyId },
      include: {
        _count: {
          select: { products: true },
        },
      },
      orderBy: { name: 'asc' },
    });
  }
}
