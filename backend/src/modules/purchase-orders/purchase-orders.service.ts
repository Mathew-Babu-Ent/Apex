import Decimal from 'decimal.js';
import { Prisma, PurchaseOrderStatus } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { PurchasesService } from '../purchases/purchases.service.js';
import {
  ConvertPurchaseOrderInput,
  CreatePurchaseOrderInput,
  UpdatePurchaseOrderInput,
  UpdatePurchaseOrderStatusInput,
} from './purchase-orders.schemas.js';

export class PurchaseOrdersService {
  /**
   * Concurrency-safe atomic generation of sequential Purchase Order numbers (e.g. PO-2026-0001).
   */
  static async getNextPoNumber(
    companyId: string,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string> {
    const currentYear = new Date().getFullYear();
    const sequence = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: 'PURCHASE_ORDER',
          year: currentYear,
        },
      },
      update: { currentValue: { increment: 1 } },
      create: {
        companyId,
        docType: 'PURCHASE_ORDER',
        year: currentYear,
        currentValue: 1,
      },
    });
    return `PO-${currentYear}-${sequence.currentValue.toString().padStart(4, '0')}`;
  }

  private static computeLines(rawItems: CreatePurchaseOrderInput['items']) {
    let subtotal = new Decimal(0);
    let taxTotal = new Decimal(0);

    const items = rawItems.map((item) => {
      const qty = new Decimal(item.quantity);
      const unitCost = BHDDecimal.roundBHD(item.unitCost);
      const taxRate = new Decimal(item.taxRate ?? 0.10);
      const lineNet = BHDDecimal.roundBHD(qty.mul(unitCost));
      const lineTax = BHDDecimal.roundBHD(lineNet.mul(taxRate));
      const lineTotal = BHDDecimal.roundBHD(lineNet.add(lineTax));

      subtotal = subtotal.add(lineNet);
      taxTotal = taxTotal.add(lineTax);

      return {
        productId: item.productId || null,
        description: item.description,
        specifications: item.specifications || null,
        quantity: qty.toNumber(),
        receivedQty: 0,
        unitCost: unitCost.toNumber(),
        taxRate: taxRate.toNumber(),
        taxAmount: lineTax.toNumber(),
        totalAmount: lineTotal.toNumber(),
      };
    });

    const totalAmount = BHDDecimal.roundBHD(subtotal.add(taxTotal));
    return { items, subtotal, taxTotal, totalAmount };
  }

  private static async verifyTenantReferences(
    tx: Prisma.TransactionClient | typeof rawPrisma,
    companyId: string,
    supplierId: string,
    expenseAccountId: string | null | undefined,
    productIds: Array<string | null | undefined>
  ) {
    await assertTenantOwned(
      tx.supplier.findFirst({ where: { id: supplierId, companyId } }),
      'Supplier',
      supplierId
    );

    if (expenseAccountId) {
      await assertTenantOwned(
        tx.account.findFirst({ where: { id: expenseAccountId, companyId } }),
        'Expense Account',
        expenseAccountId
      );
    }

    const uniqueProductIds = Array.from(new Set(productIds.filter((id): id is string => Boolean(id))));
    if (uniqueProductIds.length > 0) {
      const found = await tx.product.findMany({
        where: { id: { in: uniqueProductIds }, companyId },
        select: { id: true },
      });
      const validIds = new Set(found.map((p) => p.id));
      const missingId = uniqueProductIds.find((id) => !validIds.has(id));
      if (missingId) {
        throw new NotFoundError('Product', missingId);
      }
    }
  }

  /**
   * Create a non-posting Purchase Order (no GL or stock impact until converted to Purchase Bill).
   */
  static async createPurchaseOrder(
    companyId: string,
    userId: string,
    input: CreatePurchaseOrderInput,
    overrideId?: string
  ) {
    const computed = PurchaseOrdersService.computeLines(input.items);

    return rawPrisma.$transaction(async (tx) => {
      await PurchaseOrdersService.verifyTenantReferences(
        tx,
        companyId,
        input.supplierId,
        input.expenseAccountId,
        input.items.map((i) => i.productId)
      );

      const poNumber = await PurchaseOrdersService.getNextPoNumber(companyId, tx);
      const orderDate = input.orderDate ? new Date(input.orderDate) : new Date();
      const expectedDate = input.expectedDate ? new Date(input.expectedDate) : null;

      const purchaseOrder = await tx.purchaseOrder.create({
        data: {
          ...(overrideId ? { id: overrideId } : {}),
          companyId,
          poNumber,
          supplierId: input.supplierId,
          expenseAccountId: input.expenseAccountId || null,
          orderDate,
          expectedDate,
          subtotal: computed.subtotal.toNumber(),
          taxAmount: computed.taxTotal.toNumber(),
          totalAmount: computed.totalAmount.toNumber(),
          notes: input.notes || null,
          terms: input.terms || null,
          status: input.status ?? 'ISSUED',
          createdById: userId,
          items: { create: computed.items },
        },
        include: {
          supplier: true,
          expenseAccount: { select: { id: true, code: true, name: true } },
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PURCHASE_ORDER_CREATED',
          entityType: 'PurchaseOrder',
          entityId: purchaseOrder.id,
          newState: {
            poNumber: purchaseOrder.poNumber,
            supplierName: purchaseOrder.supplier.name,
            totalAmount: purchaseOrder.totalAmount,
            status: purchaseOrder.status,
          },
        },
      });

      return purchaseOrder;
    });
  }

  /**
   * List Purchase Orders scoped strictly to the tenant company.
   */
  static async listPurchaseOrders(
    companyId: string,
    filters: {
      supplierId?: string;
      status?: PurchaseOrderStatus;
      search?: string;
      limit: number;
      offset: number;
    }
  ) {
    const where: Prisma.PurchaseOrderWhereInput = { companyId };
    if (filters.supplierId) where.supplierId = filters.supplierId;
    if (filters.status) where.status = filters.status;
    if (filters.search) {
      where.OR = [
        { poNumber: { contains: filters.search, mode: 'insensitive' } },
        { notes: { contains: filters.search, mode: 'insensitive' } },
        { supplier: { name: { contains: filters.search, mode: 'insensitive' } } },
      ];
    }

    const [purchaseOrders, total] = await Promise.all([
      rawPrisma.purchaseOrder.findMany({
        where,
        include: {
          supplier: true,
          expenseAccount: { select: { id: true, code: true, name: true } },
          items: true,
        },
        orderBy: { createdAt: 'desc' },
        take: filters.limit,
        skip: filters.offset,
      }),
      rawPrisma.purchaseOrder.count({ where }),
    ]);

    return { purchaseOrders, total, limit: filters.limit, offset: filters.offset };
  }

  /**
   * Fetch a single tenant-owned Purchase Order by ID.
   */
  static async getPurchaseOrderById(companyId: string, id: string) {
    return assertTenantOwned(
      rawPrisma.purchaseOrder.findFirst({
        where: { id, companyId },
        include: {
          supplier: true,
          expenseAccount: { select: { id: true, code: true, name: true } },
          items: true,
          createdBy: { select: { id: true, fullName: true, email: true } },
        },
      }),
      'PurchaseOrder',
      id
    );
  }

  /**
   * Edit a non-billed, non-cancelled Purchase Order.
   */
  static async updatePurchaseOrder(
    companyId: string,
    userId: string,
    id: string,
    input: UpdatePurchaseOrderInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await assertTenantOwned(
        tx.purchaseOrder.findFirst({ where: { id, companyId }, include: { items: true } }),
        'PurchaseOrder',
        id
      );

      if (existing.status === 'BILLED' || existing.status === 'CANCELLED') {
        throw new BadRequestError(
          `Purchase Order ${existing.poNumber} with status ${existing.status} cannot be edited.`
        );
      }

      const supplierId = input.supplierId ?? existing.supplierId;
      const expenseAccountId =
        input.expenseAccountId !== undefined ? input.expenseAccountId : existing.expenseAccountId;

      await PurchaseOrdersService.verifyTenantReferences(
        tx,
        companyId,
        supplierId,
        expenseAccountId,
        input.items ? input.items.map((i) => i.productId) : []
      );

      let subtotal = existing.subtotal;
      let taxAmount = existing.taxAmount;
      let totalAmount = existing.totalAmount;
      let lineOps: Prisma.PurchaseOrderItemUpdateManyWithoutPoNestedInput | undefined;

      if (input.items) {
        const computed = PurchaseOrdersService.computeLines(input.items);
        subtotal = computed.subtotal as any;
        taxAmount = computed.taxTotal as any;
        totalAmount = computed.totalAmount as any;
        lineOps = {
          deleteMany: {},
          create: computed.items,
        };
      }

      const updated = await tx.purchaseOrder.update({
        where: { id: existing.id },
        data: {
          supplierId,
          expenseAccountId: expenseAccountId || null,
          expectedDate:
            input.expectedDate !== undefined
              ? input.expectedDate
                ? new Date(input.expectedDate)
                : null
              : existing.expectedDate,
          notes: input.notes !== undefined ? input.notes : existing.notes,
          terms: input.terms !== undefined ? input.terms : existing.terms,
          subtotal: Number(subtotal),
          taxAmount: Number(taxAmount),
          totalAmount: Number(totalAmount),
          ...(lineOps ? { items: lineOps } : {}),
        },
        include: {
          supplier: true,
          expenseAccount: { select: { id: true, code: true, name: true } },
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PURCHASE_ORDER_UPDATED',
          entityType: 'PurchaseOrder',
          entityId: updated.id,
          previousState: { totalAmount: existing.totalAmount, status: existing.status },
          newState: { totalAmount: updated.totalAmount, status: updated.status },
        },
      });

      return updated;
    });
  }

  /**
   * Transition Purchase Order status cleanly while locking BILLED documents.
   */
  static async updateStatus(
    companyId: string,
    userId: string,
    id: string,
    input: UpdatePurchaseOrderStatusInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await assertTenantOwned(
        tx.purchaseOrder.findFirst({ where: { id, companyId } }),
        'PurchaseOrder',
        id
      );

      if (existing.status === 'BILLED') {
        throw new BadRequestError(
          `Purchase Order ${existing.poNumber} has already been converted to a bill and is locked.`
        );
      }

      const updated = await tx.purchaseOrder.update({
        where: { id: existing.id },
        data: { status: input.status },
        include: {
          supplier: true,
          expenseAccount: { select: { id: true, code: true, name: true } },
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PURCHASE_ORDER_STATUS_CHANGED',
          entityType: 'PurchaseOrder',
          entityId: updated.id,
          previousState: { status: existing.status },
          newState: { status: updated.status },
        },
      });

      return updated;
    });
  }

  /**
   * 1-Click Conversion: promotes a Purchase Order into a GL-posted Supplier Purchase Bill
   * and optionally receives ordered stock quantities into Inventory (AVCO updated).
   */
  static async convertToBill(
    companyId: string,
    userId: string,
    id: string,
    input: ConvertPurchaseOrderInput = { paymentSource: 'CREDIT', updateStock: true }
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const po = await assertTenantOwned(
        tx.purchaseOrder.findFirst({
          where: { id, companyId },
          include: { items: true, supplier: true },
        }),
        'PurchaseOrder',
        id
      );

      if (po.status === 'BILLED' || po.convertedBillId) {
        throw new BadRequestError(`Purchase Order ${po.poNumber} was already converted into a bill.`);
      }
      if (po.status === 'CANCELLED') {
        throw new BadRequestError(`Cancelled Purchase Order ${po.poNumber} cannot be billed.`);
      }

      const expenseAccountId = input.expenseAccountId ?? po.expenseAccountId ?? undefined;
      const bill = await PurchasesService.createBillInTx(
        tx,
        companyId,
        userId,
        {
          supplierId: po.supplierId,
          billDate: input.billDate ?? new Date().toISOString(),
          dueDate: input.dueDate,
          paymentSource: input.paymentSource ?? 'CREDIT',
          expenseAccountId,
          notes: input.notes ?? `Converted from Purchase Order ${po.poNumber}`,
          items: po.items.map((item) => ({
            productId: item.productId ?? undefined,
            description: item.description,
            quantity: Number(item.quantity),
            unitCost: Number(item.unitCost),
            taxRate: Number(item.taxRate),
          })),
        },
        { updateStock: input.updateStock ?? true }
      );

      if (input.updateStock ?? true) {
        for (const item of po.items) {
          await tx.purchaseOrderItem.update({
            where: { id: item.id },
            data: { receivedQty: Number(item.quantity) },
          });
        }
      }

      const updatedPo = await tx.purchaseOrder.update({
        where: { id: po.id },
        data: {
          status: 'BILLED',
          convertedBillId: bill.id,
        },
        include: {
          supplier: true,
          expenseAccount: { select: { id: true, code: true, name: true } },
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PURCHASE_ORDER_CONVERTED_TO_BILL',
          entityType: 'PurchaseOrder',
          entityId: po.id,
          previousState: { status: po.status },
          newState: {
            status: 'BILLED',
            convertedBillId: bill.id,
            billNumber: bill.billNumber,
            updateStock: input.updateStock ?? true,
          },
        },
      });

      return { purchaseOrder: updatedPo, bill };
    });
  }
}
