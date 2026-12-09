import Decimal from 'decimal.js';
import { Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { JournalService } from '../accounting/journal.service.js';
import { TransactionEngine } from '../transactions/transaction.engine.js';
import { PartiesService } from '../parties/parties.service.js';
import {
  ApplyVendorCreditInput,
  CreateVendorCreditInput,
  RefundVendorCreditInput,
  VoidVendorCreditInput,
} from './vendor-credits.schemas.js';

export class VendorCreditsService {
  /**
   * Concurrency-safe atomic generation of sequential Vendor Credit numbers (`VC-YYYY-XXXX`).
   */
  static async getNextVendorCreditNumber(
    companyId: string,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string> {
    const currentYear = new Date().getFullYear();

    const sequence = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: 'VENDOR_CREDIT',
          year: currentYear,
        },
      },
      update: { currentValue: { increment: 1 } },
      create: {
        companyId,
        docType: 'VENDOR_CREDIT',
        year: currentYear,
        currentValue: 1,
      },
    });

    const padded = sequence.currentValue.toString().padStart(4, '0');
    return `VC-${currentYear}-${padded}`;
  }

  /**
   * Record a supplier Vendor Credit (`VC-YYYY-XXXX`).
   * Posts balanced GL (`Dr 2010 Accounts Payable`, `Cr 1300/5010/6xxx Cost/Inventory`, `Cr 2110 VAT Input`),
   * optionally decrements returned inventory stock (`PURCHASE_RETURN`), and applies credit against an open bill.
   */
  static async createVendorCredit(
    companyId: string,
    userId: string,
    input: CreateVendorCreditInput,
    overrideId?: string
  ) {
    // Verify linked product IDs belong to this company
    const itemProductIds = Array.from(
      new Set(input.items.map((i) => i.productId).filter((id): id is string => Boolean(id)))
    );
    if (itemProductIds.length > 0) {
      const ownedProducts = await rawPrisma.product.findMany({
        where: { id: { in: itemProductIds }, companyId },
        select: { id: true },
      });
      const validSet = new Set(ownedProducts.map((p) => p.id));
      const invalidId = itemProductIds.find((id) => !validSet.has(id));
      if (invalidId) {
        throw new NotFoundError('Product', invalidId);
      }
    }

    return rawPrisma.$transaction(async (tx) => {
      // 1. Validate Supplier ownership
      const supplier = await tx.supplier.findFirst({
        where: { id: input.supplierId, companyId },
      });
      if (!supplier) {
        throw new NotFoundError('Supplier', input.supplierId);
      }

      // 2. Validate optional linked PurchaseBill and verify it matches supplierId
      let linkedBill = null;
      if (input.billId) {
        linkedBill = await tx.purchaseBill.findFirst({
          where: { id: input.billId, companyId },
        });
        if (!linkedBill) {
          throw new NotFoundError('Purchase Bill', input.billId);
        }
        if (linkedBill.supplierId !== supplier.id) {
          throw new BadRequestError('Purchase bill belongs to a different supplier.');
        }
        if (linkedBill.status === 'CANCELLED') {
          throw new BadRequestError(`Cannot record vendor credit against cancelled bill ${linkedBill.billNumber}.`);
        }
      }

      // 3. Resolve credit account code (explicit expenseAccountId -> bill.expenseAccountId -> '1300' or '5010')
      let creditAccountCode = input.reduceStock ? '1300' : '5010';
      const targetAccountId = input.expenseAccountId ?? linkedBill?.expenseAccountId ?? null;
      if (targetAccountId) {
        const acc = await tx.account.findFirst({
          where: { id: targetAccountId, companyId },
        });
        if (!acc) {
          throw new NotFoundError('Expense Account', targetAccountId);
        }
        creditAccountCode = acc.code;
      }

      // 4. Calculate BHD totals accurately
      let subtotal = new Decimal(0);
      let taxAmount = new Decimal(0);
      const computedItems: Array<{
        productId: string | null;
        description: string;
        specifications: string | null;
        quantity: number;
        unitCost: number;
        taxRate: number;
        taxAmount: number;
        totalAmount: number;
        qtyDec: Decimal;
        unitCostDec: Decimal;
      }> = [];

      for (const item of input.items) {
        const qty = new Decimal(item.quantity);
        const unitCost = BHDDecimal.roundBHD(new Decimal(item.unitCost));
        const rate = new Decimal(item.taxRate ?? 0.10);

        const lineSub = BHDDecimal.roundBHD(qty.mul(unitCost));
        const lineTax = BHDDecimal.roundBHD(lineSub.mul(rate));
        const lineTot = lineSub.add(lineTax);

        subtotal = subtotal.add(lineSub);
        taxAmount = taxAmount.add(lineTax);

        computedItems.push({
          productId: item.productId || null,
          description: item.description,
          specifications: item.specifications || null,
          quantity: qty.toNumber(),
          unitCost: unitCost.toNumber(),
          taxRate: rate.toNumber(),
          taxAmount: lineTax.toNumber(),
          totalAmount: lineTot.toNumber(),
          qtyDec: qty,
          unitCostDec: unitCost,
        });
      }

      subtotal = BHDDecimal.roundBHD(subtotal);
      taxAmount = BHDDecimal.roundBHD(taxAmount);
      const grandTotal = subtotal.add(taxAmount);

      if (grandTotal.lte(0)) {
        throw new BadRequestError('Vendor credit total amount must be greater than zero.');
      }

      // 5. Over-crediting check on linked Purchase Bill
      if (linkedBill) {
        const existingCredits = await tx.vendorCredit.findMany({
          where: {
            companyId,
            billId: linkedBill.id,
            status: { not: 'VOID' },
          },
          select: { totalAmount: true },
        });
        const prevCreditsTotal = existingCredits.reduce(
          (sum, vc) => sum.add(new Decimal(vc.totalAmount.toString())),
          new Decimal(0)
        );
        const billTotal = new Decimal(linkedBill.totalAmount.toString());
        const remainingCreditable = BHDDecimal.roundBHD(billTotal.sub(prevCreditsTotal));
        if (grandTotal.gt(remainingCreditable)) {
          throw new BadRequestError(
            `Vendor credit total (${grandTotal.toFixed(3)} BHD) exceeds remaining creditable amount (${remainingCreditable.toFixed(3)} BHD) on bill ${linkedBill.billNumber}.`
          );
        }
      }

      // 6. Decrement stock cleanly if reduceStock == true
      const returnMovements: Array<{
        productId: string;
        qty: Decimal;
        unitCost: Decimal;
        totalCost: Decimal;
      }> = [];

      if (input.reduceStock) {
        for (const item of computedItems) {
          if (!item.productId) continue;
          const product = await tx.product.findFirst({
            where: { id: item.productId, companyId },
          });
          if (!product) throw new NotFoundError('Product', item.productId);

          const avail = new Decimal(product.stockQuantity.toString());
          if (avail.lt(item.qtyDec)) {
            throw new BadRequestError(
              `Insufficient stock on "${product.name}": available (${avail.toNumber()}) is less than return quantity (${item.qtyDec.toNumber()}).`
            );
          }

          await tx.product.update({
            where: { id: product.id },
            data: { stockQuantity: { decrement: item.quantity } },
          });

          const totalCost = BHDDecimal.roundBHD(item.qtyDec.mul(item.unitCostDec));
          returnMovements.push({
            productId: product.id,
            qty: item.qtyDec,
            unitCost: item.unitCostDec,
            totalCost,
          });
        }
      }

      // 7. Auto-apply credit against linked open bill if applyToBill == true
      let appliedAmount = new Decimal(0);
      let status: 'OPEN' | 'PARTIALLY_APPLIED' | 'APPLIED' = 'OPEN';

      if (linkedBill && input.applyToBill) {
        const billTotal = new Decimal(linkedBill.totalAmount.toString());
        const billPaid = new Decimal(linkedBill.paidAmount.toString());
        const billCredited = new Decimal(linkedBill.creditedAmount.toString());
        const billOpenBalance = BHDDecimal.roundBHD(billTotal.sub(billPaid).sub(billCredited));

        if (billOpenBalance.gt(0)) {
          appliedAmount = grandTotal.gte(billOpenBalance) ? billOpenBalance : grandTotal;
          const nextBillCredited = BHDDecimal.roundBHD(billCredited.add(appliedAmount));
          const nextBillStatus = billPaid.add(nextBillCredited).gte(billTotal) ? 'PAID' : linkedBill.status;

          await tx.purchaseBill.update({
            where: { id: linkedBill.id },
            data: {
              creditedAmount: nextBillCredited.toNumber(),
              status: nextBillStatus,
            },
          });

          status = appliedAmount.gte(grandTotal) ? 'APPLIED' : 'PARTIALLY_APPLIED';
        }
      }

      const creditNumber = await this.getNextVendorCreditNumber(companyId, tx);
      const issueDate = input.issueDate ? new Date(input.issueDate) : new Date();

      const vendorCredit = await tx.vendorCredit.create({
        data: {
          ...(overrideId ? { id: overrideId } : {}),
          companyId,
          creditNumber,
          billId: linkedBill?.id ?? null,
          supplierId: supplier.id,
          expenseAccountId: targetAccountId,
          issueDate,
          reason: input.reason || null,
          notes: input.notes || null,
          subtotal: subtotal.toNumber(),
          taxAmount: taxAmount.toNumber(),
          totalAmount: grandTotal.toNumber(),
          appliedAmount: appliedAmount.toNumber(),
          reduceStock: input.reduceStock,
          status,
          createdById: userId,
          items: {
            create: computedItems.map(({ qtyDec: _q, unitCostDec: _u, ...rest }) => rest),
          },
        },
        include: {
          supplier: true,
          bill: { select: { id: true, billNumber: true, totalAmount: true, paidAmount: true, creditedAmount: true } },
          items: true,
        },
      });

      const partyCtx = await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, supplier.id);

      // 8. Post double-entry GL transaction via TransactionEngine
      const jeDesc = linkedBill
        ? `Vendor Credit ${creditNumber} (Ref: ${linkedBill.billNumber}) — ${supplier.name}`
        : `Vendor Credit ${creditNumber} — ${supplier.name}`;

      const journalEntry = await TransactionEngine.executeTransaction(
        'VENDOR_CREDIT',
        {
          companyId,
          userId,
          referenceId: vendorCredit.id,
          referenceNumber: creditNumber,
          description: jeDesc,
          subtotal,
          taxAmount,
          totalAmount: grandTotal,
          creditAccountCode,
          supplierId: supplier.id,
          partyId: partyCtx.partyId,
        },
        1,
        tx
      );

      if (linkedBill && appliedAmount.gt(0)) {
        await tx.paymentAllocation.create({
          data: {
            companyId,
            purchaseBillId: linkedBill.id,
            vendorCreditId: vendorCredit.id,
            journalEntryId: journalEntry.id,
            amount: appliedAmount.toNumber(),
            allocationDate: issueDate,
            notes: `Auto-applied Vendor Credit ${creditNumber} to ${linkedBill.billNumber}`,
          },
        });
      }

      const finalVc = await tx.vendorCredit.update({
        where: { id: vendorCredit.id },
        data: { journalEntryId: journalEntry.id },
        include: {
          supplier: true,
          bill: { select: { id: true, billNumber: true, totalAmount: true, paidAmount: true, creditedAmount: true } },
          items: true,
          journalEntry: {
            include: {
              lines: { include: { account: { select: { code: true, name: true } } } },
            },
          },
        },
      });

      for (const mov of returnMovements) {
        await tx.stockMovement.create({
          data: {
            companyId,
            productId: mov.productId,
            movementType: 'PURCHASE_RETURN',
            quantity: -mov.qty.toNumber(),
            costPerUnit: mov.unitCost.toNumber(),
            totalCost: mov.totalCost.toNumber(),
            referenceId: vendorCredit.id,
            supplierId: supplier.id,
            journalEntryId: journalEntry.id,
            note: `Returned to supplier via Vendor Credit ${creditNumber}`,
            createdById: userId,
          },
        });
      }

      // 9. Audit Log
      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'VENDOR_CREDIT_CREATED',
          entityType: 'VendorCredit',
          entityId: vendorCredit.id,
          newState: {
            creditNumber,
            billNumber: linkedBill?.billNumber ?? null,
            supplierName: supplier.name,
            totalAmount: grandTotal.toNumber(),
            appliedAmount: appliedAmount.toNumber(),
            reduceStock: input.reduceStock,
            status,
            journalEntryNumber: journalEntry.entryNumber,
          },
        },
      });

      return { ...finalVc, journalEntryNumber: journalEntry.entryNumber };
    });
  }

  /**
   * List Vendor Credits with supplier and bill relations.
   */
  static async listVendorCredits(
    companyId: string,
    filters?: {
      supplierId?: string;
      billId?: string;
      status?: 'OPEN' | 'PARTIALLY_APPLIED' | 'APPLIED' | 'VOID';
      limit?: number;
      offset?: number;
    }
  ) {
    const where: Prisma.VendorCreditWhereInput = {
      companyId,
      ...(filters?.supplierId ? { supplierId: filters.supplierId } : {}),
      ...(filters?.billId ? { billId: filters.billId } : {}),
      ...(filters?.status ? { status: filters.status } : {}),
    };

    const limit = filters?.limit ?? 50;
    const offset = filters?.offset ?? 0;

    const [vendorCredits, total] = await Promise.all([
      rawPrisma.vendorCredit.findMany({
        where,
        include: {
          supplier: { select: { id: true, name: true, contactPerson: true, vatNumber: true } },
          bill: { select: { id: true, billNumber: true, totalAmount: true } },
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
      rawPrisma.vendorCredit.count({ where }),
    ]);

    return { total, limit, offset, vendorCredits };
  }

  /**
   * Get single Vendor Credit scoped by companyId.
   */
  static async getVendorCreditById(companyId: string, id: string) {
    const vc = await rawPrisma.vendorCredit.findFirst({
      where: { id, companyId },
      include: {
        supplier: true,
        bill: { select: { id: true, billNumber: true, totalAmount: true, paidAmount: true, creditedAmount: true } },
        items: { include: { product: { select: { id: true, sku: true, barcode: true } } } },
        journalEntry: {
          include: {
            lines: { include: { account: { select: { code: true, name: true } } } },
          },
        },
        createdBy: { select: { id: true, fullName: true, email: true } },
      },
    });
    if (!vc) throw new NotFoundError('Vendor Credit', id);
    return vc;
  }

  /**
   * Apply open Vendor Credit balance to an unpaid Purchase Bill of the same supplier.
   */
  static async applyToBill(
    companyId: string,
    userId: string,
    vendorCreditId: string,
    input: ApplyVendorCreditInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const vc = await tx.vendorCredit.findFirst({
        where: { id: vendorCreditId, companyId },
      });
      if (!vc) throw new NotFoundError('Vendor Credit', vendorCreditId);
      if (vc.status === 'VOID') {
        throw new BadRequestError(`Voided vendor credit ${vc.creditNumber} cannot be applied.`);
      }
      if (vc.status === 'APPLIED') {
        throw new BadRequestError(`Vendor credit ${vc.creditNumber} is already fully applied.`);
      }

      const bill = await tx.purchaseBill.findFirst({
        where: { id: input.billId, companyId },
      });
      if (!bill) throw new NotFoundError('Purchase Bill', input.billId);
      if (bill.supplierId !== vc.supplierId) {
        throw new BadRequestError('Target purchase bill belongs to a different supplier.');
      }
      if (bill.status === 'CANCELLED') {
        throw new BadRequestError(`Cannot apply credit to cancelled bill ${bill.billNumber}.`);
      }

      const vcTotal = new Decimal(vc.totalAmount.toString());
      const vcApplied = new Decimal(vc.appliedAmount.toString());
      const vcRemaining = BHDDecimal.roundBHD(vcTotal.sub(vcApplied));
      const applyDec = BHDDecimal.roundBHD(new Decimal(input.amount));

      if (applyDec.gt(vcRemaining)) {
        throw new BadRequestError(
          `Requested amount (${applyDec.toFixed(3)} BHD) exceeds remaining vendor credit (${vcRemaining.toFixed(3)} BHD).`
        );
      }

      const billTotal = new Decimal(bill.totalAmount.toString());
      const billPaid = new Decimal(bill.paidAmount.toString());
      const billCredited = new Decimal(bill.creditedAmount.toString());
      const billBalance = BHDDecimal.roundBHD(billTotal.sub(billPaid).sub(billCredited));

      if (applyDec.gt(billBalance)) {
        throw new BadRequestError(
          `Applied amount (${applyDec.toFixed(3)} BHD) exceeds remaining bill balance (${billBalance.toFixed(3)} BHD).`
        );
      }

      const nextBillCredited = BHDDecimal.roundBHD(billCredited.add(applyDec));
      const nextBillStatus = billPaid.add(nextBillCredited).gte(billTotal) ? 'PAID' : bill.status;

      await tx.purchaseBill.update({
        where: { id: bill.id },
        data: { creditedAmount: nextBillCredited.toNumber(), status: nextBillStatus },
      });

      await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, vc.supplierId);
      await tx.paymentAllocation.create({
        data: {
          companyId,
          purchaseBillId: bill.id,
          vendorCreditId: vc.id,
          amount: applyDec.toNumber(),
          allocationDate: new Date(),
          notes: `Applied Vendor Credit ${vc.creditNumber} to ${bill.billNumber}`,
        },
      });

      const nextVcApplied = BHDDecimal.roundBHD(vcApplied.add(applyDec));
      const nextVcStatus = nextVcApplied.gte(vcTotal) ? 'APPLIED' : 'PARTIALLY_APPLIED';

      const updatedVc = await tx.vendorCredit.update({
        where: { id: vc.id },
        data: {
          appliedAmount: nextVcApplied.toNumber(),
          status: nextVcStatus,
          ...(vc.billId ? {} : { billId: bill.id }),
        },
        include: {
          supplier: true,
          bill: { select: { id: true, billNumber: true, totalAmount: true } },
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'VENDOR_CREDIT_APPLIED',
          entityType: 'VendorCredit',
          entityId: vc.id,
          newState: {
            creditNumber: vc.creditNumber,
            targetBillNumber: bill.billNumber,
            appliedAmount: applyDec.toNumber(),
            newStatus: nextVcStatus,
          },
        },
      });

      return updatedVc;
    });
  }

  /**
   * Record cash/bank refund received from supplier for open Vendor Credit.
   * Posts balanced entry: Dr 1010 Cash / 1020 Bank / Cr 2010 Accounts Payable.
   */
  static async refundVendorCredit(
    companyId: string,
    userId: string,
    vendorCreditId: string,
    input: RefundVendorCreditInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const vc = await tx.vendorCredit.findFirst({
        where: { id: vendorCreditId, companyId },
        include: { supplier: true },
      });
      if (!vc) throw new NotFoundError('Vendor Credit', vendorCreditId);
      if (vc.status === 'VOID') {
        throw new BadRequestError(`Voided vendor credit ${vc.creditNumber} cannot receive a refund.`);
      }

      const vcTotal = new Decimal(vc.totalAmount.toString());
      const vcApplied = new Decimal(vc.appliedAmount.toString());
      const vcRemaining = BHDDecimal.roundBHD(vcTotal.sub(vcApplied));
      const refundDec = BHDDecimal.roundBHD(new Decimal(input.amount));

      if (refundDec.gt(vcRemaining)) {
        throw new BadRequestError(
          `Refund (${refundDec.toFixed(3)} BHD) exceeds remaining open vendor credit (${vcRemaining.toFixed(3)} BHD).`
        );
      }

      const refundLines: Array<{ accountCode: string; debit: Decimal; credit: Decimal; description: string; partyId?: string; partyLedgerId?: string }> = [];

      if (input.paymentSource === 'SPLIT') {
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
            debit: cashShare,
            credit: new Decimal(0),
            description: `Cash refund received from ${vc.supplier.name} (${vc.creditNumber})`,
          });
        }
        if (bankShare.gt(0)) {
          refundLines.push({
            accountCode: '1020',
            debit: bankShare,
            credit: new Decimal(0),
            description: `Bank refund received from ${vc.supplier.name} (${vc.creditNumber})`,
          });
        }
      } else {
        const debitAcc = input.paymentSource === 'CASH' ? '1010' : '1020';
        refundLines.push({
          accountCode: debitAcc,
          debit: refundDec,
          credit: new Decimal(0),
          description: `${input.paymentSource} refund received for ${vc.creditNumber}`,
        });
      }

      const partyCtx = await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, vc.supplierId);
      refundLines.push({
        accountCode: '2010',
        debit: new Decimal(0),
        credit: refundDec,
        description: `AP vendor credit settled by supplier refund (${vc.creditNumber})`,
        partyId: partyCtx.partyId,
        partyLedgerId: partyCtx.partyLedgerId,
      });

      const je = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Supplier Refund for Vendor Credit ${vc.creditNumber} (${vc.supplier.name})`,
          referenceType: 'VENDOR_CREDIT_REFUND',
          referenceId: vc.id,
          lines: refundLines,
        },
        tx
      );

      const nextApplied = BHDDecimal.roundBHD(vcApplied.add(refundDec));
      const nextStatus = nextApplied.gte(vcTotal) ? 'APPLIED' : 'PARTIALLY_APPLIED';

      const updated = await tx.vendorCredit.update({
        where: { id: vc.id },
        data: {
          appliedAmount: nextApplied.toNumber(),
          status: nextStatus,
          notes: input.notes
            ? `${vc.notes ? `${vc.notes}\n` : ''}[Refund Received ${refundDec.toFixed(3)} BHD via ${input.paymentSource}: ${input.notes}]`
            : `${vc.notes ? `${vc.notes}\n` : ''}[Refund Received ${refundDec.toFixed(3)} BHD via ${input.paymentSource}]`,
        },
        include: {
          supplier: true,
          bill: { select: { id: true, billNumber: true, totalAmount: true } },
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'VENDOR_CREDIT_REFUNDED',
          entityType: 'VendorCredit',
          entityId: vc.id,
          newState: {
            creditNumber: vc.creditNumber,
            refundAmount: refundDec.toNumber(),
            paymentSource: input.paymentSource,
            journalEntryNumber: je.entryNumber,
            status: nextStatus,
          },
        },
      });

      return { ...updated, refundJournalNumber: je.entryNumber };
    });
  }

  /**
   * Void an unapplied Vendor Credit (posts reversing journal & restores reduced inventory if applicable).
   */
  static async voidVendorCredit(
    companyId: string,
    userId: string,
    vendorCreditId: string,
    input?: VoidVendorCreditInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const vc = await tx.vendorCredit.findFirst({
        where: { id: vendorCreditId, companyId },
        include: { items: true, expenseAccount: true },
      });
      if (!vc) throw new NotFoundError('Vendor Credit', vendorCreditId);
      if (vc.status === 'VOID') {
        throw new BadRequestError(`Vendor Credit ${vc.creditNumber} is already void.`);
      }

      const appliedDec = new Decimal(vc.appliedAmount.toString());
      if (appliedDec.gt(0)) {
        throw new BadRequestError(
          `Vendor Credit ${vc.creditNumber} has ${appliedDec.toFixed(3)} BHD applied or refunded and cannot be voided.`
        );
      }

      const subtotal = BHDDecimal.roundBHD(new Decimal(vc.subtotal.toString()));
      const tax = BHDDecimal.roundBHD(new Decimal(vc.taxAmount.toString()));
      const total = BHDDecimal.roundBHD(new Decimal(vc.totalAmount.toString()));
      const origAccountCode = vc.expenseAccount?.code ?? (vc.reduceStock ? '1300' : '5010');

      const partyCtx = await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, vc.supplierId);
      const revLines: Array<{ accountCode: string; debit: Decimal; credit: Decimal; description: string; partyId?: string; partyLedgerId?: string }> = [];
      if (subtotal.gt(0)) {
        revLines.push({
          accountCode: origAccountCode,
          debit: subtotal,
          credit: new Decimal(0),
          description: `Reversal of voided Vendor Credit ${vc.creditNumber}`,
        });
      }
      if (tax.gt(0)) {
        revLines.push({
          accountCode: '2110',
          debit: tax,
          credit: new Decimal(0),
          description: `Input VAT restored from voided Vendor Credit ${vc.creditNumber}`,
        });
      }
      revLines.push({
        accountCode: '2010',
        debit: new Decimal(0),
        credit: total,
        description: `Accounts Payable restored from voided ${vc.creditNumber}`,
        partyId: partyCtx.partyId,
        partyLedgerId: partyCtx.partyLedgerId,
      });

      if (vc.reduceStock) {
        for (const item of vc.items) {
          if (!item.productId) continue;
          await tx.product.update({
            where: { id: item.productId },
            data: { stockQuantity: { increment: item.quantity } },
          });
        }
      }

      const revJe = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Void Vendor Credit ${vc.creditNumber}${input?.reason ? ` (${input.reason})` : ''}`,
          referenceType: 'VENDOR_CREDIT_VOID',
          referenceId: vc.id,
          lines: revLines,
        },
        tx
      );

      const updated = await tx.vendorCredit.update({
        where: { id: vc.id },
        data: {
          status: 'VOID',
          notes: input?.reason
            ? `${vc.notes ? `${vc.notes}\n` : ''}[VOID: ${input.reason}]`
            : `${vc.notes ? `${vc.notes}\n` : ''}[VOID]`,
        },
        include: {
          supplier: true,
          bill: { select: { id: true, billNumber: true, totalAmount: true } },
          items: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'VENDOR_CREDIT_VOIDED',
          entityType: 'VendorCredit',
          entityId: vc.id,
          previousState: { status: vc.status, totalAmount: total.toNumber() },
          newState: { status: 'VOID', reason: input?.reason ?? null, reversalJournal: revJe.entryNumber },
        },
      });

      return { ...updated, reversalJournalNumber: revJe.entryNumber };
    });
  }
}
