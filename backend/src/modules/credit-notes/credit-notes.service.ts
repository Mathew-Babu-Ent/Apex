import Decimal from 'decimal.js';
import { Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { JournalService } from '../accounting/journal.service.js';
import { TransactionEngine } from '../transactions/transaction.engine.js';
import { PartiesService } from '../parties/parties.service.js';
import {
  ApplyCreditNoteInput,
  CreateCreditNoteInput,
  RefundCreditNoteInput,
  VoidCreditNoteInput,
} from './credit-notes.schemas.js';

export class CreditNotesService {
  /**
   * Concurrency-safe atomic generation of sequential Bahrain NBR Credit Note numbers (`CN-YYYY-XXXX`).
   */
  static async getNextCreditNoteNumber(
    companyId: string,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string> {
    const currentYear = new Date().getFullYear();

    const sequence = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: 'CREDIT_NOTE',
          year: currentYear,
        },
      },
      update: { currentValue: { increment: 1 } },
      create: {
        companyId,
        docType: 'CREDIT_NOTE',
        year: currentYear,
        currentValue: 1,
      },
    });

    const padded = sequence.currentValue.toString().padStart(4, '0');
    return `CN-${currentYear}-${padded}`;
  }

  /**
   * Issue a Bahrain NBR-Compliant Tax Credit Note (`CN-YYYY-XXXX`).
   * Posts balanced reversal GL (`Dr 4010 Revenue`, `Dr 2100 Output VAT`, `Cr 1200 AR`),
   * optionally restocks returned product inventory (`Dr 1300 / Cr 5010`),
   * and can immediately apply credit against an unpaid invoice.
   */
  static async createCreditNote(
    companyId: string,
    userId: string,
    input: CreateCreditNoteInput,
    overrideId?: string
  ) {
    // 1. Validate tenant ownership of optional linked products before transaction
    const itemProductIds = Array.from(
      new Set(input.items.map((i) => i.productId).filter((id): id is string => Boolean(id)))
    );
    if (itemProductIds.length > 0) {
      const ownedProducts = await rawPrisma.product.findMany({
        where: { id: { in: itemProductIds }, companyId },
        select: { id: true },
      });
      const validIds = new Set(ownedProducts.map((p) => p.id));
      const missingId = itemProductIds.find((id) => !validIds.has(id));
      if (missingId) {
        throw new NotFoundError('Product', missingId);
      }
    }

    return rawPrisma.$transaction(async (tx) => {
      let linkedInvoice = null;
      if (input.invoiceId) {
        linkedInvoice = await tx.invoice.findFirst({
          where: { id: input.invoiceId, companyId },
          include: { customer: true },
        });
        if (!linkedInvoice) {
          throw new NotFoundError('Invoice', input.invoiceId);
        }
        if (linkedInvoice.status === 'CANCELLED') {
          throw new BadRequestError(
            `Cannot issue a credit note against cancelled invoice ${linkedInvoice.invoiceNumber}.`
          );
        }
      }

      // Resolve customer & guard against cross-customer attachment
      let resolvedCustomerId: string | null = input.customerId ?? linkedInvoice?.customerId ?? null;
      if (linkedInvoice?.customerId && input.customerId && linkedInvoice.customerId !== input.customerId) {
        throw new BadRequestError('Customer ID does not match the customer on the referenced invoice.');
      }

      let customerName = linkedInvoice?.customer?.name ?? 'Walk-in Customer';
      if (resolvedCustomerId) {
        const customer = await tx.customer.findFirst({
          where: { id: resolvedCustomerId, companyId },
        });
        if (!customer) {
          throw new NotFoundError('Customer', resolvedCustomerId);
        }
        customerName = customer.name;
      } else {
        // Every Credit Note posts Cr 1200 AR; attach a Walk-in Customer so 1200 GL and Customer subledger stay in 1:1 parity.
        const walkIn = await PartiesService.ensureWalkInCustomerInTx(tx, companyId);
        resolvedCustomerId = walkIn.customerId;
        customerName = walkIn.customerName;
      }

      // 2. Calculate BHD totals cleanly using Decimal
      let subtotal = new Decimal(0);
      let taxAmount = new Decimal(0);
      const computedItems: Array<{
        productId: string | null;
        description: string;
        specifications: string | null;
        quantity: number;
        unitPrice: number;
        taxRate: number;
        taxAmount: number;
        totalAmount: number;
        qtyDec: Decimal;
      }> = [];

      for (const item of input.items) {
        const qty = new Decimal(item.quantity);
        const price = BHDDecimal.roundBHD(new Decimal(item.unitPrice));
        const rate = new Decimal(item.taxRate ?? 0.10);

        const lineSub = BHDDecimal.roundBHD(qty.mul(price));
        const lineTax = BHDDecimal.roundBHD(lineSub.mul(rate));
        const lineTot = lineSub.add(lineTax);

        subtotal = subtotal.add(lineSub);
        taxAmount = taxAmount.add(lineTax);

        computedItems.push({
          productId: item.productId || null,
          description: item.description,
          specifications: item.specifications || null,
          quantity: qty.toNumber(),
          unitPrice: price.toNumber(),
          taxRate: rate.toNumber(),
          taxAmount: lineTax.toNumber(),
          totalAmount: lineTot.toNumber(),
          qtyDec: qty,
        });
      }

      subtotal = BHDDecimal.roundBHD(subtotal);
      taxAmount = BHDDecimal.roundBHD(taxAmount);
      const grandTotal = subtotal.add(taxAmount);

      if (grandTotal.lte(0)) {
        throw new BadRequestError('Credit note total amount must be greater than zero.');
      }

      // 3. Over-crediting protection when linked to an original Tax Invoice
      if (linkedInvoice) {
        const existingCredits = await tx.creditNote.findMany({
          where: {
            companyId,
            invoiceId: linkedInvoice.id,
            status: { not: 'VOID' },
          },
          select: { totalAmount: true },
        });
        const prevCreditedTotal = existingCredits.reduce(
          (sum, c) => sum.add(new Decimal(c.totalAmount.toString())),
          new Decimal(0)
        );
        const invTotal = new Decimal(linkedInvoice.total.toString());
        const remainingCreditable = BHDDecimal.roundBHD(invTotal.sub(prevCreditedTotal));

        if (grandTotal.gt(remainingCreditable)) {
          throw new BadRequestError(
            `Credit note total (${grandTotal.toFixed(3)} BHD) exceeds remaining creditable amount (${remainingCreditable.toFixed(3)} BHD) on invoice ${linkedInvoice.invoiceNumber}.`
          );
        }
      }

      const creditNoteNumber = await this.getNextCreditNoteNumber(companyId, tx);
      const issueDate = input.issueDate ? new Date(input.issueDate) : new Date();

      // 4. Handle Inventory Restock if requested
      let totalRestockCogs = new Decimal(0);
      const restockMovements: Array<{
        productId: string;
        qty: Decimal;
        costPerUnit: Decimal;
        totalCost: Decimal;
      }> = [];

      if (input.restockItems) {
        for (const item of computedItems) {
          if (!item.productId) continue;
          const product = await tx.product.findFirst({
            where: { id: item.productId, companyId },
          });
          if (!product) {
            throw new NotFoundError('Product', item.productId);
          }

          const unitCost = BHDDecimal.roundBHD(new Decimal(product.purchaseCost.toString()));
          const itemCogs = BHDDecimal.roundBHD(item.qtyDec.mul(unitCost));
          totalRestockCogs = totalRestockCogs.add(itemCogs);

          await tx.product.update({
            where: { id: product.id },
            data: { stockQuantity: { increment: item.quantity } },
          });

          restockMovements.push({
            productId: product.id,
            qty: item.qtyDec,
            costPerUnit: unitCost,
            totalCost: itemCogs,
          });
        }
      }

      // 5. Auto-apply against linked unpaid invoice if applyToInvoice == true
      let appliedAmount = new Decimal(0);
      let status: 'ISSUED' | 'PARTIALLY_APPLIED' | 'APPLIED' = 'ISSUED';

      if (linkedInvoice && input.applyToInvoice) {
        const invTotal = new Decimal(linkedInvoice.total.toString());
        const invPaid = new Decimal(linkedInvoice.amountPaid.toString());
        const invCredited = new Decimal(linkedInvoice.creditedAmount.toString());
        const invOpenBalance = BHDDecimal.roundBHD(invTotal.sub(invPaid).sub(invCredited));

        if (invOpenBalance.gt(0)) {
          appliedAmount = grandTotal.gte(invOpenBalance) ? invOpenBalance : grandTotal;
          const nextInvCredited = BHDDecimal.roundBHD(invCredited.add(appliedAmount));
          const nextInvSettled = invPaid.add(nextInvCredited);
          const nextInvStatus = nextInvSettled.gte(invTotal) ? 'PAID' : 'PARTIALLY_PAID';

          await tx.invoice.update({
            where: { id: linkedInvoice.id },
            data: {
              creditedAmount: nextInvCredited.toNumber(),
              status: nextInvStatus,
            },
          });

          status = appliedAmount.gte(grandTotal) ? 'APPLIED' : 'PARTIALLY_APPLIED';
        }
      }

      // 6. Create CreditNote header & lines first so we have ID for reference
      const creditNote = await tx.creditNote.create({
        data: {
          ...(overrideId ? { id: overrideId } : {}),
          companyId,
          creditNoteNumber,
          invoiceId: linkedInvoice?.id ?? null,
          customerId: resolvedCustomerId,
          issueDate,
          reason: input.reason || null,
          notes: input.notes || null,
          templateFamily: input.templateFamily || 'APEX_MODERN',
          subtotal: subtotal.toNumber(),
          taxAmount: taxAmount.toNumber(),
          totalAmount: grandTotal.toNumber(),
          appliedAmount: appliedAmount.toNumber(),
          restockItems: input.restockItems,
          status,
          createdById: userId,
          items: {
            create: computedItems.map(({ qtyDec: _q, ...rest }) => rest),
          },
        },
        include: {
          customer: true,
          invoice: { select: { id: true, invoiceNumber: true, total: true, amountPaid: true, creditedAmount: true } },
          items: true,
        },
      });

      const partyCtx = resolvedCustomerId
        ? await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, resolvedCustomerId)
        : null;

      // 7. Execute TransactionEngine CREDIT_NOTE rule (Dr 4010, Dr 2100, Cr 1200 + optional Dr 1300 / Cr 5010)
      const refDesc = linkedInvoice
        ? `Tax Credit Note ${creditNoteNumber} (Ref: ${linkedInvoice.invoiceNumber}) — ${customerName}`
        : `Tax Credit Note ${creditNoteNumber} — ${customerName}`;

      const journalEntry = await TransactionEngine.executeTransaction(
        'CREDIT_NOTE',
        {
          companyId,
          userId,
          referenceId: creditNote.id,
          referenceNumber: creditNoteNumber,
          description: refDesc,
          subtotal,
          taxAmount,
          totalAmount: grandTotal,
          costOfGoodsSold: totalRestockCogs,
          customerId: resolvedCustomerId ?? undefined,
          partyId: partyCtx?.partyId,
        },
        1,
        tx
      );

      if (linkedInvoice && appliedAmount.gt(0) && partyCtx) {
        await tx.receiptAllocation.create({
          data: {
            companyId,
            invoiceId: linkedInvoice.id,
            creditNoteId: creditNote.id,
            journalEntryId: journalEntry.id,
            amount: appliedAmount.toNumber(),
            allocationDate: issueDate,
            notes: `Auto-applied Credit Note ${creditNoteNumber} to ${linkedInvoice.invoiceNumber}`,
          },
        });
      }

      // Update CreditNote with journalEntryId & create StockMovement logs
      const finalCreditNote = await tx.creditNote.update({
        where: { id: creditNote.id },
        data: { journalEntryId: journalEntry.id },
        include: {
          customer: true,
          invoice: { select: { id: true, invoiceNumber: true, total: true, amountPaid: true, creditedAmount: true } },
          items: true,
          journalEntry: {
            include: {
              lines: { include: { account: { select: { code: true, name: true } } } },
            },
          },
        },
      });

      for (const mov of restockMovements) {
        await tx.stockMovement.create({
          data: {
            companyId,
            productId: mov.productId,
            movementType: 'SALE_RETURN',
            quantity: mov.qty.toNumber(),
            costPerUnit: mov.costPerUnit.toNumber(),
            totalCost: mov.totalCost.toNumber(),
            referenceId: creditNote.id,
            journalEntryId: journalEntry.id,
            note: `Restocked via Credit Note ${creditNoteNumber}`,
            createdById: userId,
          },
        });
      }

      // 8. Immutable Audit Log
      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'CREDIT_NOTE_ISSUED',
          entityType: 'CreditNote',
          entityId: creditNote.id,
          newState: {
            creditNoteNumber,
            invoiceNumber: linkedInvoice?.invoiceNumber ?? null,
            customerName,
            totalAmount: grandTotal.toNumber(),
            appliedAmount: appliedAmount.toNumber(),
            restockItems: input.restockItems,
            status,
            journalEntryNumber: journalEntry.entryNumber,
          },
        },
      });

      return {
        ...finalCreditNote,
        journalEntryNumber: journalEntry.entryNumber,
      };
    });
  }

  /**
   * List Credit Notes for a tenant with pagination & filtering.
   */
  static async listCreditNotes(
    companyId: string,
    filters?: {
      customerId?: string;
      invoiceId?: string;
      status?: 'ISSUED' | 'PARTIALLY_APPLIED' | 'APPLIED' | 'VOID';
      limit?: number;
      offset?: number;
    }
  ) {
    const where: Prisma.CreditNoteWhereInput = {
      companyId,
      ...(filters?.customerId ? { customerId: filters.customerId } : {}),
      ...(filters?.invoiceId ? { invoiceId: filters.invoiceId } : {}),
      ...(filters?.status ? { status: filters.status } : {}),
    };

    const limit = filters?.limit ?? 50;
    const offset = filters?.offset ?? 0;

    const [creditNotes, total] = await Promise.all([
      rawPrisma.creditNote.findMany({
        where,
        include: {
          customer: { select: { id: true, name: true, vatNumber: true, crNumber: true } },
          invoice: { select: { id: true, invoiceNumber: true, total: true } },
          items: true,
          journalEntry: {
            select: {
              id: true,
              entryNumber: true,
              lines: { include: { account: { select: { code: true, name: true } } } },
            },
          },
          createdBy: { select: { id: true, fullName: true } },
        },
        orderBy: [{ createdAt: 'desc' }],
        take: limit,
        skip: offset,
      }),
      rawPrisma.creditNote.count({ where }),
    ]);

    return { total, limit, offset, creditNotes };
  }

  /**
   * Retrieve single Credit Note scoped by tenant.
   */
  static async getCreditNoteById(companyId: string, id: string) {
    const cn = await rawPrisma.creditNote.findFirst({
      where: { id, companyId },
      include: {
        customer: true,
        invoice: { select: { id: true, invoiceNumber: true, total: true, amountPaid: true, creditedAmount: true } },
        items: { include: { product: { select: { id: true, sku: true, barcode: true } } } },
        journalEntry: {
          include: {
            lines: { include: { account: { select: { code: true, name: true } } } },
          },
        },
        createdBy: { select: { id: true, fullName: true, email: true } },
      },
    });
    if (!cn) throw new NotFoundError('Credit Note', id);
    return cn;
  }

  /**
   * Apply unapplied Credit Note balance against an open customer Invoice.
   */
  static async applyToInvoice(
    companyId: string,
    userId: string,
    creditNoteId: string,
    input: ApplyCreditNoteInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const cn = await tx.creditNote.findFirst({
        where: { id: creditNoteId, companyId },
      });
      if (!cn) throw new NotFoundError('Credit Note', creditNoteId);
      if (cn.status === 'VOID') {
        throw new BadRequestError(`Voided credit note ${cn.creditNoteNumber} cannot be applied.`);
      }
      if (cn.status === 'APPLIED') {
        throw new BadRequestError(`Credit note ${cn.creditNoteNumber} is already fully applied.`);
      }

      const invoice = await tx.invoice.findFirst({
        where: { id: input.invoiceId, companyId },
      });
      if (!invoice) throw new NotFoundError('Invoice', input.invoiceId);
      if (invoice.status === 'CANCELLED') {
        throw new BadRequestError(`Cannot apply credit to cancelled invoice ${invoice.invoiceNumber}.`);
      }

      // Guard cross-customer application when CN has an explicit customer
      if (cn.customerId && invoice.customerId && cn.customerId !== invoice.customerId) {
        throw new BadRequestError(
          'Credit note customer does not match target invoice customer.'
        );
      }

      const cnTotal = new Decimal(cn.totalAmount.toString());
      const cnApplied = new Decimal(cn.appliedAmount.toString());
      const cnRemaining = BHDDecimal.roundBHD(cnTotal.sub(cnApplied));

      const applyDec = BHDDecimal.roundBHD(new Decimal(input.amount));
      if (applyDec.gt(cnRemaining)) {
        throw new BadRequestError(
          `Requested amount (${applyDec.toFixed(3)} BHD) exceeds unapplied credit balance (${cnRemaining.toFixed(3)} BHD).`
        );
      }

      const invTotal = new Decimal(invoice.total.toString());
      const invPaid = new Decimal(invoice.amountPaid.toString());
      const invCredited = new Decimal(invoice.creditedAmount.toString());
      const invOpenBalance = BHDDecimal.roundBHD(invTotal.sub(invPaid).sub(invCredited));

      if (applyDec.gt(invOpenBalance)) {
        throw new BadRequestError(
          `Applied amount (${applyDec.toFixed(3)} BHD) exceeds remaining open balance (${invOpenBalance.toFixed(3)} BHD) on invoice ${invoice.invoiceNumber}.`
        );
      }

      const nextInvCredited = BHDDecimal.roundBHD(invCredited.add(applyDec));
      const nextInvStatus = invPaid.add(nextInvCredited).gte(invTotal) ? 'PAID' : 'PARTIALLY_PAID';

      await tx.invoice.update({
        where: { id: invoice.id },
        data: {
          creditedAmount: nextInvCredited.toNumber(),
          status: nextInvStatus,
        },
      });

      const nextCnApplied = BHDDecimal.roundBHD(cnApplied.add(applyDec));
      const nextCnStatus = nextCnApplied.gte(cnTotal) ? 'APPLIED' : 'PARTIALLY_APPLIED';

      const targetCustomerId = cn.customerId ?? invoice.customerId;
      if (targetCustomerId) {
        await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, targetCustomerId);
        await tx.receiptAllocation.create({
          data: {
            companyId,
            invoiceId: invoice.id,
            creditNoteId: cn.id,
            amount: applyDec.toNumber(),
            allocationDate: new Date(),
            notes: `Applied Credit Note ${cn.creditNoteNumber} to ${invoice.invoiceNumber}`,
          },
        });
      }

      const updatedCn = await tx.creditNote.update({
        where: { id: cn.id },
        data: {
          appliedAmount: nextCnApplied.toNumber(),
          status: nextCnStatus,
          ...(cn.invoiceId ? {} : { invoiceId: invoice.id }),
        },
        include: {
          customer: true,
          invoice: { select: { id: true, invoiceNumber: true, total: true } },
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'CREDIT_NOTE_APPLIED',
          entityType: 'CreditNote',
          entityId: cn.id,
          newState: {
            creditNoteNumber: cn.creditNoteNumber,
            targetInvoiceNumber: invoice.invoiceNumber,
            appliedAmount: applyDec.toNumber(),
            newStatus: nextCnStatus,
          },
        },
      });

      return updatedCn;
    });
  }

  /**
   * Refund remaining unapplied Credit Note balance to customer in Cash (1010) / Bank (1020).
   * Posts balanced entry: Dr 1200 Accounts Receivable / Cr 1010 Cash / 1020 Bank.
   */
  static async refundCreditNote(
    companyId: string,
    userId: string,
    creditNoteId: string,
    input: RefundCreditNoteInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const cn = await tx.creditNote.findFirst({
        where: { id: creditNoteId, companyId },
        include: { customer: true },
      });
      if (!cn) throw new NotFoundError('Credit Note', creditNoteId);
      if (cn.status === 'VOID') {
        throw new BadRequestError(`Voided credit note ${cn.creditNoteNumber} cannot be refunded.`);
      }

      const cnTotal = new Decimal(cn.totalAmount.toString());
      const cnApplied = new Decimal(cn.appliedAmount.toString());
      const cnRemaining = BHDDecimal.roundBHD(cnTotal.sub(cnApplied));

      const refundDec = BHDDecimal.roundBHD(new Decimal(input.amount));
      if (refundDec.gt(cnRemaining)) {
        throw new BadRequestError(
          `Refund (${refundDec.toFixed(3)} BHD) exceeds remaining unapplied credit (${cnRemaining.toFixed(3)} BHD).`
        );
      }

      const partyCtx = cn.customerId
        ? await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, cn.customerId)
        : null;

      const refundLines: Array<{
        accountCode: string;
        debit: Decimal;
        credit: Decimal;
        description: string;
        partyId?: string;
        partyLedgerId?: string;
      }> = [
        {
          accountCode: '1200',
          debit: refundDec,
          credit: new Decimal(0),
          description: `AR credit settled by cash/bank refund for ${cn.creditNoteNumber}`,
          partyId: partyCtx?.partyId,
          partyLedgerId: partyCtx?.partyLedgerId,
        },
      ];

      if (input.paymentMethod === 'SPLIT') {
        const cashShare =
          input.cashAmount !== undefined
            ? BHDDecimal.roundBHD(new Decimal(input.cashAmount))
            : BHDDecimal.roundBHD(refundDec.div(2));
        const bankShare =
          input.bankAmount !== undefined
            ? BHDDecimal.roundBHD(new Decimal(input.bankAmount))
            : BHDDecimal.roundBHD(refundDec.sub(cashShare));
        if (!BHDDecimal.roundBHD(cashShare.add(bankShare)).equals(refundDec)) {
          throw new BadRequestError('Split cash + bank refund shares must equal total refund amount.');
        }
        if (cashShare.gt(0)) {
          refundLines.push({
            accountCode: '1010',
            debit: new Decimal(0),
            credit: cashShare,
            description: `Cash refund payout for ${cn.creditNoteNumber}`,
          });
        }
        if (bankShare.gt(0)) {
          refundLines.push({
            accountCode: '1020',
            debit: new Decimal(0),
            credit: bankShare,
            description: `Bank refund payout for ${cn.creditNoteNumber}`,
          });
        }
      } else {
        const payAcc = input.paymentMethod === 'CASH' ? '1010' : '1020';
        refundLines.push({
          accountCode: payAcc,
          debit: new Decimal(0),
          credit: refundDec,
          description: `${input.paymentMethod} refund payout for ${cn.creditNoteNumber}`,
        });
      }

      const je = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Customer Refund for Credit Note ${cn.creditNoteNumber} (${cn.customer?.name ?? 'Walk-in'})`,
          referenceType: 'CREDIT_NOTE_REFUND',
          referenceId: cn.id,
          lines: refundLines,
        },
        tx
      );

      const nextApplied = BHDDecimal.roundBHD(cnApplied.add(refundDec));
      const nextStatus = nextApplied.gte(cnTotal) ? 'APPLIED' : 'PARTIALLY_APPLIED';

      const updated = await tx.creditNote.update({
        where: { id: cn.id },
        data: {
          appliedAmount: nextApplied.toNumber(),
          status: nextStatus,
          notes: input.notes
            ? `${cn.notes ? `${cn.notes}\n` : ''}[Refunded ${refundDec.toFixed(3)} BHD via ${input.paymentMethod}: ${input.notes}]`
            : `${cn.notes ? `${cn.notes}\n` : ''}[Refunded ${refundDec.toFixed(3)} BHD via ${input.paymentMethod}]`,
        },
        include: {
          customer: true,
          invoice: { select: { id: true, invoiceNumber: true, total: true } },
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'CREDIT_NOTE_REFUNDED',
          entityType: 'CreditNote',
          entityId: cn.id,
          newState: {
            creditNoteNumber: cn.creditNoteNumber,
            refundAmount: refundDec.toNumber(),
            paymentMethod: input.paymentMethod,
            journalEntryNumber: je.entryNumber,
            status: nextStatus,
          },
        },
      });

      return { ...updated, refundJournalNumber: je.entryNumber };
    });
  }

  /**
   * Void an unapplied Credit Note (preserves gapless sequential numbering).
   * Posts balanced reversing entry and deducts restocked items if inventory had been restored.
   */
  static async voidCreditNote(
    companyId: string,
    userId: string,
    creditNoteId: string,
    input?: VoidCreditNoteInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const cn = await tx.creditNote.findFirst({
        where: { id: creditNoteId, companyId },
        include: { items: true },
      });
      if (!cn) throw new NotFoundError('Credit Note', creditNoteId);
      if (cn.status === 'VOID') {
        throw new BadRequestError(`Credit Note ${cn.creditNoteNumber} is already void.`);
      }

      const appliedDec = new Decimal(cn.appliedAmount.toString());
      if (appliedDec.gt(0)) {
        throw new BadRequestError(
          `Credit Note ${cn.creditNoteNumber} has ${appliedDec.toFixed(3)} BHD applied or refunded and cannot be voided.`
        );
      }

      const subtotal = BHDDecimal.roundBHD(new Decimal(cn.subtotal.toString()));
      const tax = BHDDecimal.roundBHD(new Decimal(cn.taxAmount.toString()));
      const total = BHDDecimal.roundBHD(new Decimal(cn.totalAmount.toString()));

      const partyCtx = cn.customerId
        ? await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, cn.customerId)
        : null;

      const revLines: Array<{
        accountCode: string;
        debit: Decimal;
        credit: Decimal;
        description: string;
        partyId?: string;
        partyLedgerId?: string;
      }> = [
        {
          accountCode: '1200',
          debit: total,
          credit: new Decimal(0),
          description: `AR restored from voided Credit Note ${cn.creditNoteNumber}`,
          partyId: partyCtx?.partyId,
          partyLedgerId: partyCtx?.partyLedgerId,
        },
      ];
      if (subtotal.gt(0)) {
        revLines.push({
          accountCode: '4010',
          debit: new Decimal(0),
          credit: subtotal,
          description: `Sales revenue restored from voided ${cn.creditNoteNumber}`,
        });
      }
      if (tax.gt(0)) {
        revLines.push({
          accountCode: '2100',
          debit: new Decimal(0),
          credit: tax,
          description: `Output VAT restored from voided ${cn.creditNoteNumber}`,
        });
      }

      // Reverse restocked inventory if restockItems was true
      let restockCogs = new Decimal(0);
      if (cn.restockItems) {
        for (const item of cn.items) {
          if (!item.productId) continue;
          const product = await tx.product.findFirst({ where: { id: item.productId, companyId } });
          if (!product) continue;
          const qtyDec = new Decimal(item.quantity.toString());
          const availDec = new Decimal(product.stockQuantity.toString());
          if (availDec.lt(qtyDec)) {
            throw new BadRequestError(
              `Cannot void Credit Note ${cn.creditNoteNumber}: product ${product.name} stock (${availDec.toNumber()}) is below previously restocked quantity (${qtyDec.toNumber()}).`
            );
          }
          const unitCost = BHDDecimal.roundBHD(new Decimal(product.purchaseCost.toString()));
          restockCogs = restockCogs.add(BHDDecimal.roundBHD(qtyDec.mul(unitCost)));

          await tx.product.update({
            where: { id: product.id },
            data: { stockQuantity: { decrement: item.quantity } },
          });
        }

        if (restockCogs.gt(0)) {
          revLines.push(
            {
              accountCode: '5010',
              debit: restockCogs,
              credit: new Decimal(0),
              description: `COGS restored from voided ${cn.creditNoteNumber}`,
            },
            {
              accountCode: '1300',
              debit: new Decimal(0),
              credit: restockCogs,
              description: `Inventory reversal from voided ${cn.creditNoteNumber}`,
            }
          );
        }
      }

      const revJe = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Void Credit Note ${cn.creditNoteNumber}${input?.reason ? ` (${input.reason})` : ''}`,
          referenceType: 'CREDIT_NOTE_VOID',
          referenceId: cn.id,
          lines: revLines,
        },
        tx
      );

      const updated = await tx.creditNote.update({
        where: { id: cn.id },
        data: {
          status: 'VOID',
          notes: input?.reason
            ? `${cn.notes ? `${cn.notes}\n` : ''}[VOID: ${input.reason}]`
            : `${cn.notes ? `${cn.notes}\n` : ''}[VOID]`,
        },
        include: {
          customer: true,
          invoice: { select: { id: true, invoiceNumber: true, total: true } },
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'CREDIT_NOTE_VOIDED',
          entityType: 'CreditNote',
          entityId: cn.id,
          previousState: { status: cn.status, totalAmount: total.toNumber() },
          newState: { status: 'VOID', reason: input?.reason ?? null, reversalJournal: revJe.entryNumber },
        },
      });

      return { ...updated, reversalJournalNumber: revJe.entryNumber };
    });
  }
}
