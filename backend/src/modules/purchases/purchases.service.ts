import Decimal from 'decimal.js';
import { Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { JournalService } from '../accounting/journal.service.js';
import { CreatePurchaseBillInput, RecordBillPaymentInput } from './purchases.schemas.js';

export class PurchasesService {
  /**
   * Concurrency-safe atomic generation of sequential bill number (e.g. "BILL-2026-0001").
   */
  static async getNextBillNumber(
    companyId: string,
    tx: Prisma.TransactionClient = rawPrisma
  ): Promise<string> {
    const currentYear = new Date().getFullYear();

    const sequence = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: 'PURCHASE_BILL',
          year: currentYear,
        },
      },
      update: {
        currentValue: { increment: 1 },
      },
      create: {
        companyId,
        docType: 'PURCHASE_BILL',
        year: currentYear,
        currentValue: 1,
      },
    });

    const padded = sequence.currentValue.toString().padStart(4, '0');
    return `BILL-${currentYear}-${padded}`;
  }

  /**
   * Create a supplier purchase bill with double-entry expense ledger recording.
   */
  static async createBill(companyId: string, userId: string, input: CreatePurchaseBillInput) {
    return rawPrisma.$transaction((tx) => PurchasesService.createBillInTx(tx, companyId, userId, input));
  }

  /**
   * Transaction-scoped supplier bill creation shared between direct bill recording and PO conversion.
   */
  static async createBillInTx(
    tx: Prisma.TransactionClient,
    companyId: string,
    userId: string,
    input: CreatePurchaseBillInput,
    options: { updateStock?: boolean } = {}
  ) {
    const updateStock = options.updateStock ?? true;

    // 1. Verify Supplier exists
    const supplier = await tx.supplier.findFirst({
      where: { id: input.supplierId, companyId },
    });

    if (!supplier) {
      throw new NotFoundError('Supplier', input.supplierId);
    }

    // 2. Resolve expense account code (fail explicitly if foreign or nonexistent account ID supplied)
    let expenseAccountCode = '5010'; // Default: Cost of Goods Sold
    if (input.expenseAccountId) {
      const customAcc = await tx.account.findFirst({
        where: { id: input.expenseAccountId, companyId },
      });
      if (!customAcc) {
        throw new NotFoundError('Expense Account', input.expenseAccountId);
      }
      expenseAccountCode = customAcc.code;
    }

    // 2b. Verify all linked catalog product IDs belong to this company (prevents cross-tenant FK attachment)
    const billProductIds = Array.from(
      new Set(input.items.map((i) => i.productId).filter((id): id is string => Boolean(id)))
    );
    if (billProductIds.length > 0) {
      const tenantProducts = await tx.product.findMany({
        where: { id: { in: billProductIds }, companyId },
        select: { id: true },
      });
      const validSet = new Set(tenantProducts.map((p) => p.id));
      const invalidProductId = billProductIds.find((id) => !validSet.has(id));
      if (invalidProductId) {
        throw new NotFoundError('Product', invalidProductId);
      }
    }

    // 3. Compute item totals with BHD decimal precision
    let subtotalDec = new Decimal(0);
    let taxTotalDec = new Decimal(0);

    const calculatedItems = input.items.map((item) => {
      const qty = new Decimal(item.quantity);
      const unitCost = BHDDecimal.roundBHD(new Decimal(item.unitCost));
      const lineSubtotal = BHDDecimal.roundBHD(qty.mul(unitCost));
      const taxRate = new Decimal(item.taxRate ?? 0.10);
      const taxAmount = BHDDecimal.roundBHD(lineSubtotal.mul(taxRate));
      const lineTotal = lineSubtotal.add(taxAmount);

      subtotalDec = subtotalDec.add(lineSubtotal);
      taxTotalDec = taxTotalDec.add(taxAmount);

      return {
        productId: item.productId,
        description: item.description,
        quantity: qty.toNumber(),
        unitCost: unitCost.toNumber(),
        taxRate: taxRate.toNumber(),
        taxAmount: taxAmount.toNumber(),
        lineTotal: lineTotal.toNumber(),
      };
    });

    const totalAmountDec = subtotalDec.add(taxTotalDec);
    const billDate = input.billDate ? new Date(input.billDate) : new Date();
    const dueDate = input.dueDate
      ? new Date(input.dueDate)
      : new Date(billDate.getTime() + 30 * 24 * 60 * 60 * 1000); // Default 30-day term

    const isPaidUpfront = input.paymentSource === 'CASH' || input.paymentSource === 'BANK';
    const initialStatus = isPaidUpfront ? 'PAID' : 'PENDING';
    const paidAmount = isPaidUpfront ? totalAmountDec.toNumber() : 0;

    const billNumber = await PurchasesService.getNextBillNumber(companyId, tx);

    // 4. Construct Journal Lines for Double-Entry Posting
    const journalLines = [
      {
        accountCode: expenseAccountCode,
        debit: subtotalDec,
        credit: new Decimal(0),
        description: `Bill ${billNumber} items - ${supplier.name}`,
      },
    ];

    if (taxTotalDec.gt(0)) {
      journalLines.push({
        accountCode: '2110', // VAT Input Tax (Recoverable)
        debit: taxTotalDec,
        credit: new Decimal(0),
        description: `VAT 10% recoverable for ${billNumber}`,
      });
    }

    let creditAccountCode = '2010'; // Accounts Payable
    if (input.paymentSource === 'CASH') {
      creditAccountCode = '1010'; // Cash on Hand
    } else if (input.paymentSource === 'BANK') {
      creditAccountCode = '1020'; // Bank Account
    }

    journalLines.push({
      accountCode: creditAccountCode,
      debit: new Decimal(0),
      credit: totalAmountDec,
      description: `Settlement for ${billNumber} to ${supplier.name}`,
    });

    // Post Journal Entry
    const journalEntry = await JournalService.postEntry(
      {
        companyId,
        userId,
        description: `Supplier Bill ${billNumber}: ${supplier.name}`,
        referenceType: 'PURCHASE',
        transactionDate: billDate,
        lines: journalLines,
      },
      tx
    );

    // 5. Create Purchase Bill Record
    const bill = await tx.purchaseBill.create({
      data: {
        companyId,
        billNumber,
        supplierId: supplier.id,
        billDate,
        dueDate,
        subtotal: subtotalDec.toNumber(),
        taxAmount: taxTotalDec.toNumber(),
        totalAmount: totalAmountDec.toNumber(),
        paidAmount,
        status: initialStatus,
        paymentSource: input.paymentSource,
        expenseAccountId: input.expenseAccountId,
        journalEntryId: journalEntry.id,
        createdById: userId,
        notes: input.notes,
        items: {
          create: calculatedItems,
        },
      },
      include: {
        supplier: true,
        items: true,
        journalEntry: true,
      },
    });

    // 6. Update product stock levels & moving AVCO for any linked products
    if (updateStock) {
      for (const item of input.items) {
        if (item.productId) {
          const product = await tx.product.findFirst({
            where: { id: item.productId, companyId },
          });

          if (product) {
            const currentStock = new Decimal(product.stockQuantity.toString());
            const currentAvco = new Decimal(product.purchaseCost.toString());
            const incomingQty = new Decimal(item.quantity);
            const incomingCost = new Decimal(item.unitCost);

            const currentVal = currentStock.mul(currentAvco);
            const incomingVal = incomingQty.mul(incomingCost);
            const newTotalQty = currentStock.add(incomingQty);
            const newAvco = newTotalQty.gt(0)
              ? BHDDecimal.roundBHD(currentVal.add(incomingVal).div(newTotalQty))
              : incomingCost;

            await tx.product.update({
              where: { id: product.id },
              data: {
                stockQuantity: newTotalQty.toNumber(),
                purchaseCost: newAvco.toNumber(),
              },
            });

            await tx.stockMovement.create({
              data: {
                companyId,
                productId: product.id,
                movementType: 'PURCHASE_RECEIPT',
                quantity: incomingQty.toNumber(),
                costPerUnit: incomingCost.toNumber(),
                totalCost: incomingVal.toNumber(),
                referenceId: bill.id,
                supplierId: supplier.id,
                createdById: userId,
              },
            });
          }
        }
      }
    }

    // 7. Audit Log
    await tx.auditLog.create({
      data: {
        companyId,
        userId,
        action: 'PURCHASE_BILL_CREATED',
        entityType: 'PurchaseBill',
        entityId: bill.id,
        newState: {
          billNumber: bill.billNumber,
          supplierName: supplier.name,
          totalAmount: bill.totalAmount,
          status: bill.status,
        },
      },
    });

    return bill;
  }

  /**
   * Record payment against an outstanding purchase bill.
   */
  static async recordPayment(
    companyId: string,
    userId: string,
    billId: string,
    input: RecordBillPaymentInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const bill = await tx.purchaseBill.findFirst({
        where: { id: billId, companyId },
        include: { supplier: true },
      });

      if (!bill) {
        throw new NotFoundError('Purchase Bill', billId);
      }

      if (bill.status === 'PAID') {
        throw new BadRequestError(`Bill ${bill.billNumber} is already fully paid.`);
      }

      if (bill.status === 'CANCELLED') {
        throw new BadRequestError(`Cannot record payment on cancelled bill ${bill.billNumber}.`);
      }

      const paymentDec = BHDDecimal.roundBHD(new Decimal(input.amount));
      const currentPaidDec = new Decimal(bill.paidAmount.toString());
      const currentCreditedDec = new Decimal(bill.creditedAmount.toString());
      const totalAmountDec = new Decimal(bill.totalAmount.toString());
      const remainingBalance = BHDDecimal.roundBHD(totalAmountDec.sub(currentPaidDec).sub(currentCreditedDec));

      if (paymentDec.gt(remainingBalance)) {
        throw new BadRequestError(
          `Payment (${paymentDec.toFixed(3)} BHD) exceeds remaining bill balance (${remainingBalance.toFixed(3)} BHD).`
        );
      }

      const newPaidDec = currentPaidDec.add(paymentDec);
      const isFullyPaid = newPaidDec.add(currentCreditedDec).gte(totalAmountDec);
      const newStatus = isFullyPaid ? 'PAID' : 'PENDING';

      const paymentLines: any[] = [
        {
          accountCode: '2010', // Accounts Payable
          debit: paymentDec,
          credit: new Decimal(0),
          description: `Payment for ${bill.billNumber}`,
        },
      ];

      if (input.paymentSource === 'SPLIT') {
        const cashShare = input.cashAmount !== undefined
          ? BHDDecimal.roundBHD(input.cashAmount)
          : BHDDecimal.roundBHD(paymentDec.div(2));
        const bankShare = input.bankAmount !== undefined
          ? BHDDecimal.roundBHD(input.bankAmount)
          : BHDDecimal.roundBHD(paymentDec.sub(cashShare));
        paymentLines.push(
          {
            accountCode: '1010',
            debit: new Decimal(0),
            credit: cashShare,
            description: `Cash disbursement for ${bill.billNumber}`,
          },
          {
            accountCode: '1020',
            debit: new Decimal(0),
            credit: bankShare,
            description: `Bank disbursement for ${bill.billNumber}`,
          }
        );
      } else {
        const creditAccountCode = input.paymentSource === 'CASH' ? '1010' : '1020';
        paymentLines.push({
          accountCode: creditAccountCode,
          debit: new Decimal(0),
          credit: paymentDec,
          description: `Disbursement from ${input.paymentSource}`,
        });
      }

      // Double-entry payment posting:
      // Debit: Accounts Payable (2010) - decreases liability
      // Credit: Cash (1010) or Bank (1020) - decreases asset
      await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Bill Payment ${bill.billNumber} - ${bill.supplier.name}`,
          referenceType: 'PURCHASE',
          referenceId: bill.id,
          transactionDate: input.paymentDate ? new Date(input.paymentDate) : new Date(),
          lines: paymentLines,
        },
        tx
      );

      // Update bill
      const updated = await tx.purchaseBill.update({
        where: { id: bill.id },
        data: {
          paidAmount: newPaidDec.toNumber(),
          status: newStatus,
        },
        include: {
          supplier: true,
          items: true,
        },
      });

      // Audit Log
      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PURCHASE_BILL_PAYMENT',
          entityType: 'PurchaseBill',
          entityId: bill.id,
          newState: {
            paymentAmount: paymentDec.toNumber(),
            paymentSource: input.paymentSource,
            newPaidTotal: newPaidDec.toNumber(),
            status: newStatus,
          },
        },
      });

      return updated;
    });
  }

  /**
   * List purchase bills with filtering and pagination.
   */
  static async listBills(
    companyId: string,
    filters?: {
      supplierId?: string;
      status?: 'DRAFT' | 'PENDING' | 'PAID' | 'OVERDUE' | 'CANCELLED';
      startDate?: Date;
      endDate?: Date;
      limit?: number;
      offset?: number;
    }
  ) {
    const where: Prisma.PurchaseBillWhereInput = {
      companyId,
      ...(filters?.supplierId ? { supplierId: filters.supplierId } : {}),
      ...(filters?.status ? { status: filters.status } : {}),
      ...(filters?.startDate || filters?.endDate
        ? {
            billDate: {
              ...(filters?.startDate ? { gte: filters.startDate } : {}),
              ...(filters?.endDate ? { lte: filters.endDate } : {}),
            },
          }
        : {}),
    };

    const limit = filters?.limit ?? 50;
    const offset = filters?.offset ?? 0;

    const [bills, total] = await Promise.all([
      rawPrisma.purchaseBill.findMany({
        where,
        include: {
          supplier: true,
          items: true,
          createdBy: {
            select: { id: true, fullName: true, email: true },
          },
        },
        orderBy: { billDate: 'desc' },
        take: limit,
        skip: offset,
      }),
      rawPrisma.purchaseBill.count({ where }),
    ]);

    return { total, limit, offset, bills };
  }

  /**
   * Get single bill by ID.
   */
  static async getBillById(companyId: string, billId: string) {
    const bill = await rawPrisma.purchaseBill.findFirst({
      where: { id: billId, companyId },
      include: {
        supplier: true,
        items: {
          include: {
            product: true,
          },
        },
        journalEntry: {
          include: {
            lines: {
              include: {
                account: true,
              },
            },
          },
        },
        createdBy: {
          select: { id: true, fullName: true, email: true },
        },
      },
    });

    if (!bill) {
      throw new NotFoundError('Purchase Bill', billId);
    }

    return bill;
  }
}
