import Decimal from 'decimal.js';
import { DisbursementSource, Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import {
  normalizeDisbursementSource,
  resolveCreditAccountForSource,
  validateAndEnsureFundingInTx,
} from '../../core/accounting/funding.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { JournalService } from '../accounting/journal.service.js';
import { PartiesService } from '../parties/parties.service.js';
import {
  CreatePurchaseBillInput,
  RecordBillPaymentInput,
  UpdatePurchaseBillInput,
} from './purchases.schemas.js';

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

    // 1. Resolve or auto-create Supplier + Party + SupplierProfile + AP PartyLedger
    let supplier: { id: string; name: string; partyId: string | null } | null = null;
    if (input.newSupplier) {
      const existingParty = await tx.party.findFirst({
        where: { companyId, name: { equals: input.newSupplier.name.trim(), mode: 'insensitive' } },
      });
      const party = existingParty ?? (await tx.party.create({
        data: {
          companyId,
          name: input.newSupplier.name.trim(),
          partyType: 'COMPANY',
          phone: input.newSupplier.phone?.trim() || null,
          email: input.newSupplier.email?.trim() || null,
          vatNumber: input.newSupplier.vatNumber?.trim() || null,
          isActive: true,
        },
      }));
      await PartiesService.syncRolesAndLedgersInTx(tx, companyId, party.id, {
        ensureSupplier: true,
      });
      const linkedSup = await tx.supplier.findFirst({
        where: { companyId, partyId: party.id },
      });
      if (!linkedSup) {
        throw new BadRequestError('Failed to provision Supplier profile for new supplier.');
      }
      supplier = linkedSup;
      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'SUPPLIER_AUTO_CREATED',
          entityType: 'Party',
          entityId: party.id,
          newState: { name: party.name, supplierId: linkedSup.id },
        },
      });
    } else if (input.partyId) {
      const party = await assertTenantOwned(
        tx.party.findFirst({ where: { id: input.partyId, companyId } }),
        'Party',
        input.partyId
      );
      await PartiesService.syncRolesAndLedgersInTx(tx, companyId, party.id, {
        ensureSupplier: true,
      });
      const linkedSup = await tx.supplier.findFirst({
        where: { companyId, partyId: party.id },
      });
      if (!linkedSup) {
        throw new NotFoundError('Supplier', input.partyId);
      }
      supplier = linkedSup;
    } else if (input.supplierId) {
      supplier = await tx.supplier.findFirst({
        where: { id: input.supplierId, companyId },
      });
      if (!supplier) {
        throw new NotFoundError('Supplier', input.supplierId);
      }
    }

    if (!supplier) {
      throw new BadRequestError('A valid Supplier or Party is required for Purchase Bills.');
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

    const effectiveFunding = input.fundingSource
      ? normalizeDisbursementSource(input.fundingSource)
      : normalizeDisbursementSource(input.paymentSource);
    const fundingCheck = await validateAndEnsureFundingInTx(
      tx,
      companyId,
      effectiveFunding,
      input.fundedByUserId,
      input.fundedByLabel,
      input.fundedByPartyId
    );

    const isPaidUpfront = effectiveFunding !== DisbursementSource.CREDIT;
    const initialStatus = isPaidUpfront ? 'PAID' : 'PENDING';
    const paidAmount = isPaidUpfront ? totalAmountDec.toNumber() : 0;
    const legacyPaymentSource =
      effectiveFunding === DisbursementSource.CASH
        ? 'CASH'
        : effectiveFunding === DisbursementSource.BANK_TRANSFER
          ? 'BANK'
          : 'CREDIT';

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

    const creditAccountCode = resolveCreditAccountForSource(effectiveFunding, {
      creditAccount: '2010',
    });

    const partyCtx = await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, supplier.id);

    journalLines.push({
      accountCode: creditAccountCode,
      debit: new Decimal(0),
      credit: totalAmountDec,
      description:
        creditAccountCode === '2010'
          ? `Payable for ${billNumber} to ${supplier.name}`
          : fundingCheck.isReimbursable
            ? `Funded by ${fundingCheck.resolvedLabel ?? 'Staff/Shareholder'} for ${billNumber}`
            : effectiveFunding === DisbursementSource.OWNER_CAPITAL
              ? `Owner capital contribution for ${billNumber}`
              : `Settlement for ${billNumber} to ${supplier.name}`,
      ...(creditAccountCode === '2010'
        ? { partyId: partyCtx.partyId, partyLedgerId: partyCtx.partyLedgerId }
        : {}),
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
        partyId: partyCtx.partyId,
        billDate,
        dueDate,
        subtotal: subtotalDec.toNumber(),
        taxAmount: taxTotalDec.toNumber(),
        totalAmount: totalAmountDec.toNumber(),
        paidAmount,
        status: initialStatus,
        paymentSource: legacyPaymentSource,
        fundingSource: effectiveFunding,
        fundedByUserId: fundingCheck.resolvedUserId,
        fundedByPartyId: fundingCheck.resolvedPartyId,
        fundedByLabel: fundingCheck.resolvedLabel,
        reimbursementStatus: fundingCheck.isReimbursable ? 'PENDING' : null,
        reimbursedAmount: 0,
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

      const partyCtx = await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, bill.supplierId);

      const paymentLines: any[] = [
        {
          accountCode: '2010', // Accounts Payable
          debit: paymentDec,
          credit: new Decimal(0),
          description: `Payment for ${bill.billNumber}`,
          partyId: partyCtx.partyId,
          partyLedgerId: partyCtx.partyLedgerId,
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
        const normalized = normalizeDisbursementSource(input.paymentSource);
        const fundingCheck = await validateAndEnsureFundingInTx(
          tx,
          companyId,
          normalized,
          input.fundedByUserId,
          input.fundedByLabel,
          input.fundedByPartyId
        );
        paymentLines.push({
          accountCode: fundingCheck.creditAccountCode,
          debit: new Decimal(0),
          credit: paymentDec,
          description: fundingCheck.isReimbursable
            ? `Paid by ${fundingCheck.resolvedLabel ?? 'Staff/Shareholder'} for ${bill.billNumber}`
            : `Disbursement from ${input.paymentSource}`,
        });
      }

      const nextFundingSource =
        input.paymentSource === 'SPLIT'
          ? DisbursementSource.BANK_TRANSFER
          : normalizeDisbursementSource(input.paymentSource);
      const nextFundingInfo =
        input.paymentSource === 'SPLIT'
          ? {
              isReimbursable: false,
              resolvedUserId: null as string | null,
              resolvedPartyId: null as string | null,
              resolvedLabel: null as string | null,
            }
          : await validateAndEnsureFundingInTx(
              tx,
              companyId,
              nextFundingSource,
              input.fundedByUserId,
              input.fundedByLabel,
              input.fundedByPartyId
            );

      // Double-entry payment posting:
      // Debit: Accounts Payable (2010) - decreases liability
      // Credit: Cash (1010) or Bank (1020) - decreases asset
      const paymentDate = input.paymentDate ? new Date(input.paymentDate) : new Date();
      const paymentJe = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Bill Payment ${bill.billNumber} - ${bill.supplier.name}`,
          referenceType: 'PURCHASE',
          referenceId: bill.id,
          transactionDate: paymentDate,
          lines: paymentLines,
        },
        tx
      );

      await tx.paymentAllocation.create({
        data: {
          companyId,
          purchaseBillId: bill.id,
          journalEntryId: paymentJe.id,
          amount: paymentDec.toNumber(),
          allocationDate: paymentDate,
          notes: `Bill payment (${bill.billNumber})`,
        },
      });

      // Update bill
      const updated = await tx.purchaseBill.update({
        where: { id: bill.id },
        data: {
          paidAmount: newPaidDec.toNumber(),
          status: newStatus,
          fundingSource: nextFundingSource,
          ...(nextFundingInfo.isReimbursable
            ? {
                fundedByUserId: nextFundingInfo.resolvedUserId,
                fundedByPartyId: nextFundingInfo.resolvedPartyId,
                fundedByLabel: nextFundingInfo.resolvedLabel,
                reimbursementStatus: 'PENDING',
              }
            : {}),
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

  /**
   * Edit an unpaid/pending Purchase Bill's details and line items, atomically re-balancing its JournalEntry.
   */
  static async updateBill(
    companyId: string,
    userId: string,
    billId: string,
    input: UpdatePurchaseBillInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await tx.purchaseBill.findFirst({
        where: { id: billId, companyId },
        include: {
          supplier: true,
          items: true,
          journalEntry: {
            include: { lines: { include: { account: true } } },
          },
        },
      });

      if (!existing) {
        throw new NotFoundError('Purchase Bill', billId);
      }
      if (existing.status === 'CANCELLED') {
        throw new BadRequestError(`Cannot edit cancelled bill ${existing.billNumber}.`);
      }
      if (new Decimal(existing.paidAmount.toString()).gt(0) || existing.status === 'PAID') {
        throw new BadRequestError(
          `Bill ${existing.billNumber} has payments recorded. Revert payment to Unpaid before editing.`
        );
      }

      const targetSupplierId = input.supplierId ?? existing.supplierId;
      if (input.supplierId && input.supplierId !== existing.supplierId) {
        await assertTenantOwned(
          tx.supplier.findFirst({ where: { id: input.supplierId, companyId } }),
          'Supplier',
          input.supplierId
        );
      }

      let expenseAccountCode = '5010';
      if (input.expenseAccountId) {
        const acc = await assertTenantOwned(
          tx.account.findFirst({ where: { id: input.expenseAccountId, companyId } }),
          'Expense Account',
          input.expenseAccountId
        );
        expenseAccountCode = acc.code;
      } else if (existing.journalEntry?.lines.some((l) => l.account.code === '1300')) {
        expenseAccountCode = '1300';
      } else if (existing.expenseAccountId) {
        const prevAcc = await tx.account.findFirst({
          where: { id: existing.expenseAccountId, companyId },
        });
        if (prevAcc) expenseAccountCode = prevAcc.code;
      }

      const itemsSource =
        input.items ??
        existing.items.map((it) => ({
          productId: it.productId ?? undefined,
          description: it.description,
          quantity: Number(it.quantity),
          unitCost: Number(it.unitCost),
          taxRate: Number(it.taxRate),
        }));

      let subtotalDec = new Decimal(0);
      let taxTotalDec = new Decimal(0);

      const calculatedItems = [];
      for (const item of itemsSource) {
        if (item.productId) {
          await assertTenantOwned(
            tx.product.findFirst({ where: { id: item.productId, companyId } }),
            'Product',
            item.productId
          );
        }
        const qty = new Decimal(item.quantity);
        const unitCost = new Decimal(item.unitCost);
        const lineSub = BHDDecimal.roundBHD(qty.mul(unitCost));
        const lineTax = BHDDecimal.roundBHD(lineSub.mul(item.taxRate ?? 0.1));
        const lineTotal = lineSub.add(lineTax);

        subtotalDec = subtotalDec.add(lineSub);
        taxTotalDec = taxTotalDec.add(lineTax);

        calculatedItems.push({
          productId: item.productId ?? null,
          description: item.description,
          quantity: qty.toNumber(),
          unitCost: unitCost.toNumber(),
          taxRate: item.taxRate ?? 0.1,
          taxAmount: lineTax.toNumber(),
          lineTotal: lineTotal.toNumber(),
        });
      }

      const totalAmountDec = BHDDecimal.roundBHD(subtotalDec.add(taxTotalDec));

      if (existing.journalEntryId && existing.journalEntry?.status === 'POSTED') {
        const partyCtx = await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, targetSupplierId);
        const newLines = [
          {
            accountCode: expenseAccountCode,
            debit: subtotalDec,
            credit: new Decimal(0),
            description: `Bill ${existing.billNumber} items`,
          },
          ...(taxTotalDec.gt(0)
            ? [
                {
                  accountCode: '2110',
                  debit: taxTotalDec,
                  credit: new Decimal(0),
                  description: `VAT 10% recoverable for ${existing.billNumber}`,
                },
              ]
            : []),
          {
            accountCode: '2010',
            debit: new Decimal(0),
            credit: totalAmountDec,
            description: `Accounts Payable for ${existing.billNumber}`,
            partyId: partyCtx.partyId,
            partyLedgerId: partyCtx.partyLedgerId,
          },
        ];

        const codes = [...new Set(newLines.map((l) => l.accountCode))];
        const accounts = await tx.account.findMany({
          where: { companyId, code: { in: codes } },
        });
        const accountMap = new Map(accounts.map((a) => [a.code, a.id]));
        for (const code of codes) {
          if (!accountMap.has(code)) {
            throw new BadRequestError(`Required account code ${code} not found.`);
          }
        }

        const totalDr = newLines.reduce((s, l) => s.add(l.debit), new Decimal(0));
        const totalCr = newLines.reduce((s, l) => s.add(l.credit), new Decimal(0));
        BHDDecimal.assertBalanced(totalDr, totalCr);

        await tx.journalLine.deleteMany({
          where: { journalEntryId: existing.journalEntryId },
        });
        await tx.journalEntry.update({
          where: { id: existing.journalEntryId },
          data: {
            lines: {
              create: newLines.map((l: any) => ({
                accountId: accountMap.get(l.accountCode)!,
                debit: BHDDecimal.roundBHD(l.debit).toNumber(),
                credit: BHDDecimal.roundBHD(l.credit).toNumber(),
                description: l.description,
                partyId: l.partyId ?? null,
                partyLedgerId: l.partyLedgerId ?? null,
              })),
            },
          },
        });
      }

      await tx.purchaseBillItem.deleteMany({ where: { purchaseBillId: billId } });

      const updated = await tx.purchaseBill.update({
        where: { id: billId },
        data: {
          supplierId: targetSupplierId,
          billDate: input.billDate ? new Date(input.billDate) : existing.billDate,
          dueDate: input.dueDate ? new Date(input.dueDate) : existing.dueDate,
          expenseAccountId:
            input.expenseAccountId !== undefined
              ? input.expenseAccountId
              : existing.expenseAccountId,
          notes: input.notes !== undefined ? input.notes : existing.notes,
          subtotal: subtotalDec.toNumber(),
          taxAmount: taxTotalDec.toNumber(),
          totalAmount: totalAmountDec.toNumber(),
          paymentSource: 'CREDIT',
          items: { create: calculatedItems },
        },
        include: {
          supplier: true,
          items: true,
          journalEntry: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PURCHASE_BILL_UPDATED',
          entityType: 'PurchaseBill',
          entityId: billId,
          previousState: {
            billNumber: existing.billNumber,
            totalAmount: Number(existing.totalAmount),
          },
          newState: {
            billNumber: updated.billNumber,
            totalAmount: Number(updated.totalAmount),
          },
        },
      });

      return updated;
    });
  }

  /**
   * Revert all Cash/Bank payments on a Purchase Bill back to Unpaid (PENDING) and post a compensating reversal.
   */
  static async revertPayment(
    companyId: string,
    userId: string,
    billId: string,
    reason?: string
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const bill = await tx.purchaseBill.findFirst({
        where: { id: billId, companyId },
        include: { supplier: true },
      });

      if (!bill) {
        throw new NotFoundError('Purchase Bill', billId);
      }
      if (bill.status === 'CANCELLED') {
        throw new BadRequestError(`Cannot revert payment on cancelled bill ${bill.billNumber}.`);
      }

      const paidDec = BHDDecimal.roundBHD(new Decimal(bill.paidAmount.toString()));
      if (paidDec.lte(0)) {
        throw new BadRequestError(`Bill ${bill.billNumber} has no payments to revert.`);
      }
      if (
        bill.reimbursementStatus === 'PAID' ||
        bill.reimbursementStatus === 'PARTIALLY_PAID' ||
        new Decimal(bill.reimbursedAmount?.toString() ?? '0').gt(0)
      ) {
        throw new BadRequestError(
          `Cannot revert payment on ${bill.billNumber} because the employee/shareholder reimbursement has already been settled. Reverse the reimbursement first.`
        );
      }

      const partyCtx = await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, bill.supplierId);
      const restoreAccountCode = resolveCreditAccountForSource(
        bill.fundingSource ?? bill.paymentSource,
        { creditAccount: '1020' }
      );
      if (['2030', '2040', '3010'].includes(restoreAccountCode)) {
        await validateAndEnsureFundingInTx(tx, companyId, bill.fundingSource);
      }
      const reversalJe = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Revert payment on ${bill.billNumber} - ${bill.supplier.name}${reason ? ` (${reason})` : ''}`,
          referenceType: 'REVERSAL',
          referenceId: bill.id,
          lines: [
            {
              accountCode: restoreAccountCode,
              debit: paidDec,
              credit: new Decimal(0),
              description: `Restore ${bill.fundingSource ?? bill.paymentSource} from reverted ${bill.billNumber}`,
            },
            {
              accountCode: '2010',
              debit: new Decimal(0),
              credit: paidDec,
              description: `Restore Accounts Payable for ${bill.billNumber}`,
              partyId: partyCtx.partyId,
              partyLedgerId: partyCtx.partyLedgerId,
            },
          ],
        },
        tx
      );

      await tx.paymentAllocation.create({
        data: {
          companyId,
          purchaseBillId: bill.id,
          journalEntryId: reversalJe.id,
          amount: paidDec.neg().toNumber(),
          allocationDate: new Date(),
          notes: `Bill payment reverted (${bill.billNumber})`,
        },
      });

      const updated = await tx.purchaseBill.update({
        where: { id: billId },
        data: {
          paidAmount: 0,
          status: 'PENDING',
          paymentSource: 'CREDIT',
          fundingSource: DisbursementSource.CREDIT,
          fundedByUserId: null,
          fundedByLabel: null,
          reimbursementStatus: null,
          reimbursedAmount: 0,
        },
        include: {
          supplier: true,
          items: true,
          journalEntry: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PURCHASE_BILL_PAYMENT_REVERTED',
          entityType: 'PurchaseBill',
          entityId: billId,
          previousState: {
            billNumber: bill.billNumber,
            paidAmount: paidDec.toNumber(),
            status: bill.status,
          },
          newState: {
            billNumber: bill.billNumber,
            paidAmount: 0,
            status: 'PENDING',
            reversalEntryNumber: reversalJe.entryNumber,
            reason: reason || 'Reverted to Unpaid',
          },
        },
      });

      return updated;
    });
  }

  /**
   * Cancel an unpaid Purchase Bill while preserving its sequential BILL-* number and reversing its JournalEntry.
   */
  static async cancelBill(
    companyId: string,
    userId: string,
    billId: string,
    reason?: string
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const bill = await tx.purchaseBill.findFirst({
        where: { id: billId, companyId },
        include: {
          supplier: true,
          journalEntry: {
            include: { lines: { include: { account: true } } },
          },
        },
      });

      if (!bill) {
        throw new NotFoundError('Purchase Bill', billId);
      }
      if (bill.status === 'CANCELLED') {
        throw new BadRequestError(`Bill ${bill.billNumber} is already cancelled.`);
      }
      if (new Decimal(bill.paidAmount.toString()).gt(0) || bill.status === 'PAID') {
        throw new BadRequestError(
          `Bill ${bill.billNumber} has payments recorded. Revert payment to Unpaid before cancelling.`
        );
      }

      let reversalEntryNumber: string | null = null;
      if (bill.journalEntry && bill.journalEntry.status !== 'REVERSED') {
        const partyCtx = await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, bill.supplierId);
        const reversingLines = bill.journalEntry.lines.map((l) => ({
          accountCode: l.account.code,
          debit: new Decimal(l.credit.toString()),
          credit: new Decimal(l.debit.toString()),
          description: `Reversal (${bill.billNumber}): ${l.description ?? ''}`,
          ...(l.account.code === '2010'
            ? { partyId: l.partyId ?? partyCtx.partyId, partyLedgerId: l.partyLedgerId ?? partyCtx.partyLedgerId }
            : {}),
        }));

        const revJe = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `REVERSAL of ${bill.journalEntry.entryNumber} (Cancelled ${bill.billNumber})`,
            referenceType: 'REVERSAL',
            referenceId: bill.journalEntry.id,
            lines: reversingLines,
          },
          tx
        );
        reversalEntryNumber = revJe.entryNumber;

        await tx.journalEntry.update({
          where: { id: bill.journalEntry.id },
          data: {
            status: 'REVERSED',
            reversedById: userId,
            reversalPairId: revJe.id,
          },
        });
      }

      const cancelNote = reason?.trim()
        ? `${bill.notes ? `${bill.notes}\n` : ''}[CANCELLED]: ${reason.trim()}`
        : bill.notes;

      const updated = await tx.purchaseBill.update({
        where: { id: billId },
        data: {
          status: 'CANCELLED',
          notes: cancelNote,
        },
        include: {
          supplier: true,
          items: true,
          journalEntry: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PURCHASE_BILL_CANCELLED',
          entityType: 'PurchaseBill',
          entityId: billId,
          previousState: {
            billNumber: bill.billNumber,
            status: bill.status,
          },
          newState: {
            billNumber: bill.billNumber,
            status: 'CANCELLED',
            reversalEntryNumber,
            reason: reason || 'Cancelled from Purchases',
          },
        },
      });

      return updated;
    });
  }
}
