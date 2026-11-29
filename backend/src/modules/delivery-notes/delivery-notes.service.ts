import { DeliveryNoteStatus, Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { CreateDeliveryNoteInput, UpdateDeliveryNoteStatusInput } from './delivery-notes.schemas.js';

// Safe non-financial projection ensuring zero pricing, cost, or margin leakage to warehouse slips (STRIDE: I).
const SAFE_DN_INCLUDE = {
  customer: {
    select: { id: true, name: true, phone: true, address: true },
  },
  invoice: {
    select: { id: true, invoiceNumber: true, orderNumber: true, issueDate: true },
  },
  items: {
    select: {
      id: true,
      productId: true,
      description: true,
      specifications: true,
      orderedQty: true,
      dispatchedQty: true,
    },
  },
} satisfies Prisma.DeliveryNoteInclude;

export class DeliveryNotesService {
  /**
   * Concurrency-safe gapless Delivery Note number generator (`DN-YYYY-XXXX`).
   */
  static async getNextDnNumber(
    companyId: string,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string> {
    const currentYear = new Date().getFullYear();
    const seq = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: 'DELIVERY_NOTE',
          year: currentYear,
        },
      },
      update: { currentValue: { increment: 1 } },
      create: {
        companyId,
        docType: 'DELIVERY_NOTE',
        year: currentYear,
        currentValue: 1,
      },
    });
    return `DN-${currentYear}-${seq.currentValue.toString().padStart(4, '0')}`;
  }

  /**
   * Issue a non-posting warehouse Delivery Note (`DN-YYYY-XXXX`) from an Invoice or standalone.
   * Explicitly strips all unit prices, taxes, costs, and margins from persisted packing lines.
   */
  static async createDeliveryNote(
    companyId: string,
    userId: string,
    input: CreateDeliveryNoteInput,
    overrideId?: string
  ) {
    return rawPrisma.$transaction(async (tx) => {
      let customerId = input.customerId ?? null;
      let shippingAddress = input.shippingAddress?.trim() || null;

      let resolvedItems: Array<{
        productId: string | null;
        description: string;
        specifications: string | null;
        orderedQty: number;
        dispatchedQty: number;
      }> = [];

      if (input.invoiceId) {
        const invoice = await assertTenantOwned(
          tx.invoice.findFirst({
            where: { id: input.invoiceId, companyId },
            include: { customer: true, lines: true },
          }),
          'Invoice',
          input.invoiceId
        );

        if (invoice.status === 'CANCELLED') {
          throw new BadRequestError(`Cannot generate Delivery Note for cancelled invoice ${invoice.invoiceNumber}.`);
        }

        customerId = customerId ?? invoice.customerId;
        shippingAddress = shippingAddress ?? invoice.customer?.address ?? null;

        if (!input.items || input.items.length === 0) {
          resolvedItems = invoice.lines.map((line) => ({
            productId: line.productId,
            description: line.description,
            specifications: line.specifications,
            orderedQty: Number(line.quantity),
            dispatchedQty: Number(line.quantity),
          }));
        }
      }

      if (input.items && input.items.length > 0) {
        resolvedItems = input.items.map((it) => ({
          productId: it.productId || null,
          description: it.description,
          specifications: it.specifications || null,
          orderedQty: it.orderedQty,
          dispatchedQty: it.dispatchedQty,
        }));
      }

      if (resolvedItems.length === 0) {
        throw new BadRequestError('Delivery Note must include at least one item to dispatch.');
      }

      if (customerId) {
        const cust = await assertTenantOwned(
          tx.customer.findFirst({ where: { id: customerId, companyId } }),
          'Customer',
          customerId
        );
        shippingAddress = shippingAddress ?? cust.address ?? null;
      }

      const uniqueProductIds = Array.from(
        new Set(resolvedItems.map((i) => i.productId).filter((id): id is string => Boolean(id)))
      );
      if (uniqueProductIds.length > 0) {
        const found = await tx.product.findMany({
          where: { id: { in: uniqueProductIds }, companyId },
          select: { id: true },
        });
        const validSet = new Set(found.map((p) => p.id));
        const missing = uniqueProductIds.find((id) => !validSet.has(id));
        if (missing) {
          throw new NotFoundError('Product', missing);
        }
      }

      const dnNumber = await DeliveryNotesService.getNextDnNumber(companyId, tx);
      const deliveryDate = input.deliveryDate ? new Date(input.deliveryDate) : new Date();

      const deliveryNote = await tx.deliveryNote.create({
        data: {
          ...(overrideId ? { id: overrideId } : {}),
          companyId,
          dnNumber,
          invoiceId: input.invoiceId || null,
          customerId,
          deliveryDate,
          shippingAddress,
          driverName: input.driverName || null,
          vehicleNumber: input.vehicleNumber || null,
          notes: input.notes || null,
          status: 'PENDING',
          createdById: userId,
          items: { create: resolvedItems },
        },
        include: SAFE_DN_INCLUDE,
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'DELIVERY_NOTE_CREATED',
          entityType: 'DeliveryNote',
          entityId: deliveryNote.id,
          newState: {
            dnNumber: deliveryNote.dnNumber,
            invoiceId: deliveryNote.invoiceId,
            itemCount: resolvedItems.length,
          },
        },
      });

      return deliveryNote;
    });
  }

  /**
   * List Delivery Notes with redacted pricing fields.
   */
  static async listDeliveryNotes(
    companyId: string,
    filters: {
      invoiceId?: string;
      customerId?: string;
      status?: DeliveryNoteStatus;
      search?: string;
      limit: number;
      offset: number;
    }
  ) {
    const where: Prisma.DeliveryNoteWhereInput = { companyId };
    if (filters.invoiceId) where.invoiceId = filters.invoiceId;
    if (filters.customerId) where.customerId = filters.customerId;
    if (filters.status) where.status = filters.status;
    if (filters.search) {
      where.OR = [
        { dnNumber: { contains: filters.search, mode: 'insensitive' } },
        { driverName: { contains: filters.search, mode: 'insensitive' } },
        { customer: { name: { contains: filters.search, mode: 'insensitive' } } },
      ];
    }

    const [deliveryNotes, total] = await Promise.all([
      rawPrisma.deliveryNote.findMany({
        where,
        include: SAFE_DN_INCLUDE,
        orderBy: { createdAt: 'desc' },
        take: filters.limit,
        skip: filters.offset,
      }),
      rawPrisma.deliveryNote.count({ where }),
    ]);

    return { deliveryNotes, total, limit: filters.limit, offset: filters.offset };
  }

  static async getDeliveryNoteById(companyId: string, id: string) {
    return assertTenantOwned(
      rawPrisma.deliveryNote.findFirst({
        where: { id, companyId },
        include: SAFE_DN_INCLUDE,
      }),
      'DeliveryNote',
      id
    );
  }

  /**
   * Update dispatch status (`PENDING` -> `DISPATCHED` -> `DELIVERED` | `CANCELLED`).
   */
  static async updateStatus(
    companyId: string,
    userId: string,
    id: string,
    input: UpdateDeliveryNoteStatusInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await assertTenantOwned(
        tx.deliveryNote.findFirst({ where: { id, companyId } }),
        'DeliveryNote',
        id
      );

      if (existing.status === 'DELIVERED' || existing.status === 'CANCELLED') {
        throw new BadRequestError(
          `Delivery Note ${existing.dnNumber} is already ${existing.status} and cannot be modified.`
        );
      }

      const updated = await tx.deliveryNote.update({
        where: { id: existing.id },
        data: {
          status: input.status,
          receivedByName: input.receivedByName ?? existing.receivedByName,
          deliveredAt: input.status === 'DELIVERED' ? new Date() : existing.deliveredAt,
        },
        include: SAFE_DN_INCLUDE,
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'DELIVERY_NOTE_STATUS_CHANGED',
          entityType: 'DeliveryNote',
          entityId: updated.id,
          previousState: { status: existing.status },
          newState: { status: updated.status, receivedByName: updated.receivedByName },
        },
      });

      return updated;
    });
  }
}
