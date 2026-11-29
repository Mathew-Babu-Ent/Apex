import Decimal from 'decimal.js';
import { EstimateStatus, Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { InvoicingService } from '../invoicing/invoicing.service.js';
import {
  ConvertEstimateInput,
  CreateEstimateInput,
  UpdateEstimateInput,
  UpdateEstimateStatusInput,
} from './estimates.schemas.js';

export class EstimatesService {
  /**
   * Concurrency-safe atomic generation of sequential Estimate numbers (e.g. EST-2026-0001).
   */
  static async getNextEstimateNumber(
    companyId: string,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string> {
    const currentYear = new Date().getFullYear();
    const sequence = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: 'ESTIMATE',
          year: currentYear,
        },
      },
      update: { currentValue: { increment: 1 } },
      create: {
        companyId,
        docType: 'ESTIMATE',
        year: currentYear,
        currentValue: 1,
      },
    });
    return `EST-${currentYear}-${sequence.currentValue.toString().padStart(4, '0')}`;
  }

  private static computeLines(
    rawItems: CreateEstimateInput['items'],
    isTaxInclusive: boolean
  ) {
    let subtotal = new Decimal(0);
    let taxTotal = new Decimal(0);

    const items = rawItems.map((line) => {
      const qty = new Decimal(line.quantity);
      const unitPrice = BHDDecimal.roundBHD(line.unitPrice);
      const discount = BHDDecimal.roundBHD(line.discountAmount ?? 0);
      const taxRate = new Decimal(line.taxRate ?? 0.10);

      const lineGross = BHDDecimal.roundBHD(unitPrice.mul(qty));
      if (discount.gt(lineGross)) {
        throw new BadRequestError(
          `Discount (${discount.toFixed(3)} BHD) exceeds line gross (${lineGross.toFixed(3)} BHD) for "${line.description}".`
        );
      }

      const discountedGross = BHDDecimal.roundBHD(lineGross.sub(discount));
      let lineNet: Decimal;
      let lineTax: Decimal;
      let lineTotal: Decimal;

      if (isTaxInclusive && taxRate.gt(0)) {
        lineTotal = discountedGross;
        lineNet = BHDDecimal.roundBHD(discountedGross.div(new Decimal(1).add(taxRate)));
        lineTax = BHDDecimal.roundBHD(lineTotal.sub(lineNet));
      } else {
        lineNet = discountedGross;
        lineTax = BHDDecimal.roundBHD(lineNet.mul(taxRate));
        lineTotal = BHDDecimal.roundBHD(lineNet.add(lineTax));
      }

      subtotal = subtotal.add(lineNet);
      taxTotal = taxTotal.add(lineTax);

      return {
        productId: line.productId || null,
        description: line.description,
        specifications: line.specifications || null,
        quantity: qty.toNumber(),
        unitPrice: unitPrice.toNumber(),
        discountAmount: discount.toNumber(),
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
    customerId: string | null | undefined,
    productIds: Array<string | null | undefined>
  ) {
    if (customerId) {
      await assertTenantOwned(
        tx.customer.findFirst({ where: { id: customerId, companyId } }),
        'Customer',
        customerId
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
   * Create a non-posting Sales Estimate / Quotation (zero GL impact until converted to Invoice).
   */
  static async createEstimate(
    companyId: string,
    userId: string,
    input: CreateEstimateInput,
    overrideId?: string
  ) {
    const computed = EstimatesService.computeLines(input.items, input.isTaxInclusive ?? false);

    return rawPrisma.$transaction(async (tx) => {
      await EstimatesService.verifyTenantReferences(
        tx,
        companyId,
        input.customerId,
        input.items.map((i) => i.productId)
      );

      const estimateNumber = await EstimatesService.getNextEstimateNumber(companyId, tx);
      const issueDate = input.issueDate ? new Date(input.issueDate) : new Date();
      const expiryDate = new Date(input.expiryDate);

      const estimate = await tx.estimate.create({
        data: {
          ...(overrideId ? { id: overrideId } : {}),
          companyId,
          estimateNumber,
          customerId: input.customerId || null,
          orderNumber: input.orderNumber || null,
          subject: input.subject || null,
          issueDate,
          expiryDate,
          templateFamily: input.templateFamily || 'APEX_MODERN',
          isTaxInclusive: input.isTaxInclusive ?? false,
          subtotal: computed.subtotal.toNumber(),
          taxAmount: computed.taxTotal.toNumber(),
          totalAmount: computed.totalAmount.toNumber(),
          customerNotes: input.customerNotes || null,
          terms: input.terms || null,
          status: input.status ?? 'DRAFT',
          createdById: userId,
          items: { create: computed.items },
        },
        include: {
          customer: true,
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'ESTIMATE_CREATED',
          entityType: 'Estimate',
          entityId: estimate.id,
          newState: {
            estimateNumber: estimate.estimateNumber,
            totalAmount: estimate.totalAmount,
            status: estimate.status,
          },
        },
      });

      return estimate;
    });
  }

  /**
   * List estimates scoped strictly to the tenant company.
   */
  static async listEstimates(
    companyId: string,
    filters: {
      customerId?: string;
      status?: EstimateStatus;
      search?: string;
      limit: number;
      offset: number;
    }
  ) {
    const where: Prisma.EstimateWhereInput = { companyId };
    if (filters.customerId) where.customerId = filters.customerId;
    if (filters.status) where.status = filters.status;
    if (filters.search) {
      where.OR = [
        { estimateNumber: { contains: filters.search, mode: 'insensitive' } },
        { subject: { contains: filters.search, mode: 'insensitive' } },
        { customer: { name: { contains: filters.search, mode: 'insensitive' } } },
      ];
    }

    const [estimates, total] = await Promise.all([
      rawPrisma.estimate.findMany({
        where,
        include: {
          customer: true,
          items: true,
        },
        orderBy: { createdAt: 'desc' },
        take: filters.limit,
        skip: filters.offset,
      }),
      rawPrisma.estimate.count({ where }),
    ]);

    return { estimates, total, limit: filters.limit, offset: filters.offset };
  }

  /**
   * Fetch a single tenant-owned estimate with full line specifications.
   */
  static async getEstimateById(companyId: string, id: string) {
    return assertTenantOwned(
      rawPrisma.estimate.findFirst({
        where: { id, companyId },
        include: {
          customer: true,
          items: true,
          createdBy: { select: { id: true, fullName: true, email: true } },
        },
      }),
      'Estimate',
      id
    );
  }

  /**
   * Update a non-converted Estimate (content, line items, expiry, or template family).
   */
  static async updateEstimate(
    companyId: string,
    userId: string,
    id: string,
    input: UpdateEstimateInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await assertTenantOwned(
        tx.estimate.findFirst({ where: { id, companyId }, include: { items: true } }),
        'Estimate',
        id
      );

      if (existing.status === 'CONVERTED') {
        throw new BadRequestError(`Converted estimate ${existing.estimateNumber} cannot be edited.`);
      }

      const customerId = input.customerId !== undefined ? input.customerId : existing.customerId;
      const isTaxInclusive = input.isTaxInclusive ?? existing.isTaxInclusive;

      await EstimatesService.verifyTenantReferences(
        tx,
        companyId,
        customerId,
        input.items ? input.items.map((i) => i.productId) : []
      );

      let lineOps: Prisma.EstimateItemUpdateManyWithoutEstimateNestedInput | undefined;
      let subtotal = existing.subtotal;
      let taxAmount = existing.taxAmount;
      let totalAmount = existing.totalAmount;

      if (input.items) {
        const computed = EstimatesService.computeLines(input.items, isTaxInclusive);
        subtotal = computed.subtotal as any;
        taxAmount = computed.taxTotal as any;
        totalAmount = computed.totalAmount as any;
        lineOps = {
          deleteMany: {},
          create: computed.items,
        };
      }

      const updated = await tx.estimate.update({
        where: { id: existing.id },
        data: {
          customerId: customerId || null,
          orderNumber: input.orderNumber !== undefined ? input.orderNumber : existing.orderNumber,
          subject: input.subject !== undefined ? input.subject : existing.subject,
          expiryDate: input.expiryDate ? new Date(input.expiryDate) : existing.expiryDate,
          templateFamily: input.templateFamily ?? existing.templateFamily,
          isTaxInclusive,
          customerNotes: input.customerNotes !== undefined ? input.customerNotes : existing.customerNotes,
          terms: input.terms !== undefined ? input.terms : existing.terms,
          subtotal: Number(subtotal),
          taxAmount: Number(taxAmount),
          totalAmount: Number(totalAmount),
          ...(lineOps ? { items: lineOps } : {}),
        },
        include: { customer: true, items: true },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'ESTIMATE_UPDATED',
          entityType: 'Estimate',
          entityId: updated.id,
          previousState: { totalAmount: existing.totalAmount, status: existing.status },
          newState: { totalAmount: updated.totalAmount, status: updated.status },
        },
      });

      return updated;
    });
  }

  /**
   * Transition an Estimate status cleanly (non-posting workflow state machine).
   */
  static async updateStatus(
    companyId: string,
    userId: string,
    id: string,
    input: UpdateEstimateStatusInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await assertTenantOwned(
        tx.estimate.findFirst({ where: { id, companyId } }),
        'Estimate',
        id
      );

      if (existing.status === 'CONVERTED') {
        throw new BadRequestError(
          `Estimate ${existing.estimateNumber} has already been converted to an invoice and is locked.`
        );
      }

      const updated = await tx.estimate.update({
        where: { id: existing.id },
        data: { status: input.status },
        include: { customer: true, items: true },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'ESTIMATE_STATUS_CHANGED',
          entityType: 'Estimate',
          entityId: updated.id,
          previousState: { status: existing.status },
          newState: { status: updated.status },
        },
      });

      return updated;
    });
  }

  /**
   * 1-Click Conversion: atomically promotes an Estimate into a GL-posted Tax Invoice.
   */
  static async convertToInvoice(
    companyId: string,
    userId: string,
    id: string,
    input: ConvertEstimateInput = {}
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const estimate = await assertTenantOwned(
        tx.estimate.findFirst({
          where: { id, companyId },
          include: { items: true, customer: true },
        }),
        'Estimate',
        id
      );

      if (estimate.status === 'CONVERTED' || estimate.convertedInvoiceId) {
        throw new BadRequestError(
          `Estimate ${estimate.estimateNumber} was already converted into an invoice.`
        );
      }
      if (estimate.status === 'DECLINED') {
        throw new BadRequestError(
          `Declined estimate ${estimate.estimateNumber} cannot be converted to an invoice.`
        );
      }

      // Map estimate items to invoice lines using exact net unit values so totals match 100%
      const invoiceLines = estimate.items.map((item) => {
        const qty = new Decimal(item.quantity.toString());
        const taxRate = new Decimal(item.taxRate.toString());
        const itemTax = new Decimal(item.taxAmount.toString());
        const itemTotal = new Decimal(item.totalAmount.toString());
        const netTotal = BHDDecimal.roundBHD(itemTotal.sub(itemTax));

        const exactNetUnit = BHDDecimal.roundBHD(netTotal.div(qty));
        const recomputedNet = BHDDecimal.roundBHD(exactNetUnit.mul(qty));

        if (recomputedNet.equals(netTotal)) {
          return {
            productId: item.productId ?? undefined,
            description: item.description,
            specifications: item.specifications ?? undefined,
            quantity: qty.toNumber(),
            unitPrice: exactNetUnit.toNumber(),
            taxRate: taxRate.toNumber(),
          };
        }

        // Preserve exact penny-precise net total when discount causes non-terminating unit split
        const discountNote = ` (${qty.toString()} qty bundled net from ${estimate.estimateNumber})`;
        return {
          productId: item.productId ?? undefined,
          description: item.description,
          specifications: ((item.specifications ?? '') + discountNote).trim(),
          quantity: 1,
          unitPrice: netTotal.toNumber(),
          taxRate: taxRate.toNumber(),
        };
      });

      const dueDateIso =
        input.dueDate ??
        new Date(Date.now() + 15 * 24 * 60 * 60 * 1000).toISOString();

      const invoice = await InvoicingService.createInvoiceInTx(tx, companyId, userId, {
        customerId: estimate.customerId,
        dueDate: dueDateIso,
        orderNumber: estimate.orderNumber ?? estimate.estimateNumber,
        subject: estimate.subject ?? `Converted from ${estimate.estimateNumber}`,
        paymentTerms: input.paymentTerms ?? 'Net 15',
        templateFamily: input.templateFamily ?? estimate.templateFamily ?? 'APEX_MODERN',
        isTaxInclusive: false, // Line unit prices above are already computed tax-exclusive net
        customerNotes: estimate.customerNotes,
        termsAndConditions: estimate.terms,
        notes: input.notes ?? `Converted from Estimate ${estimate.estimateNumber}`,
        lines: invoiceLines,
      });

      const updatedEstimate = await tx.estimate.update({
        where: { id: estimate.id },
        data: {
          status: 'CONVERTED',
          convertedInvoiceId: invoice.id,
        },
        include: {
          customer: true,
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'ESTIMATE_CONVERTED_TO_INVOICE',
          entityType: 'Estimate',
          entityId: estimate.id,
          previousState: { status: estimate.status },
          newState: {
            status: 'CONVERTED',
            convertedInvoiceId: invoice.id,
            invoiceNumber: invoice.invoiceNumber,
          },
        },
      });

      return { estimate: updatedEstimate, invoice };
    });
  }
}
