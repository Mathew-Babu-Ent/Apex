import Decimal from 'decimal.js';
import { Prisma, VoucherStatus } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { JournalService } from '../accounting/journal.service.js';
import { CreatePaymentVoucherInput, CreateReceiptVoucherInput } from './vouchers.schemas.js';

export class VouchersService {
  /**
   * Concurrency-safe gapless voucher number generator (`RV-YYYY-XXXX` / `PV-YYYY-XXXX`).
   */
  static async getNextVoucherNumber(
    companyId: string,
    kind: 'RECEIPT_VOUCHER' | 'PAYMENT_VOUCHER',
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string> {
    const currentYear = new Date().getFullYear();
    const seq = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: kind,
          year: currentYear,
        },
      },
      update: { currentValue: { increment: 1 } },
      create: {
        companyId,
        docType: kind,
        year: currentYear,
        currentValue: 1,
      },
    });
    const prefix = kind === 'RECEIPT_VOUCHER' ? 'RV' : 'PV';
    return `${prefix}-${currentYear}-${seq.currentValue.toString().padStart(4, '0')}`;
  }

  /**
   * Normalizes Cash/Bank split validation and produces matching GL cash/bank lines.
   */
  private static resolveCashBankSplit(
    paymentMethod: 'CASH' | 'BANK' | 'SPLIT',
    totalAmount: Decimal,
    cashInput: number | undefined,
    bankInput: number | undefined,
    side: 'DEBIT' | 'CREDIT',
    memo: string
  ) {
    let cashShare = new Decimal(0);
    let bankShare = new Decimal(0);

    if (paymentMethod === 'CASH') {
      cashShare = totalAmount;
    } else if (paymentMethod === 'BANK') {
      bankShare = totalAmount;
    } else {
      cashShare =
        cashInput !== undefined ? BHDDecimal.roundBHD(cashInput) : BHDDecimal.roundBHD(totalAmount.div(2));
      bankShare =
        bankInput !== undefined ? BHDDecimal.roundBHD(bankInput) : BHDDecimal.roundBHD(totalAmount.sub(cashShare));

      if (!cashShare.add(bankShare).equals(totalAmount)) {
        throw new BadRequestError(
          `Split Cash (${cashShare.toFixed(3)}) + Bank (${bankShare.toFixed(3)}) must equal Voucher total (${totalAmount.toFixed(3)} BHD).`
        );
      }
      if (cashShare.lt(0) || bankShare.lt(0)) {
        throw new BadRequestError('Split Cash and Bank shares cannot be negative.');
      }
    }

    const lines: Array<{ accountCode: string; debit: Decimal; credit: Decimal; description: string }> = [];
    if (cashShare.gt(0)) {
      lines.push({
        accountCode: '1010',
        debit: side === 'DEBIT' ? cashShare : new Decimal(0),
        credit: side === 'CREDIT' ? cashShare : new Decimal(0),
        description: `${memo} (Cash 1010)`,
      });
    }
    if (bankShare.gt(0)) {
      lines.push({
        accountCode: '1020',
        debit: side === 'DEBIT' ? bankShare : new Decimal(0),
        credit: side === 'CREDIT' ? bankShare : new Decimal(0),
        description: `${memo} (Bank 1020)`,
      });
    }

    return { cashShare, bankShare, lines };
  }

  /**
   * Issue a standardized Receipt Voucher (`RV-YYYY-XXXX`) and post Dr Cash/Bank -> Cr AR (1200).
   * If linked to an Invoice, settles `amountPaid` & status atomically inside the same transaction.
   */
  static async createReceiptVoucher(
    companyId: string,
    userId: string,
    input: CreateReceiptVoucherInput,
    overrideId?: string
  ) {
    const amountDec = BHDDecimal.roundBHD(input.amount);
    if (amountDec.lte(0)) {
      throw new BadRequestError('Receipt Voucher amount must be positive.');
    }

    return rawPrisma.$transaction(async (tx) => {
      let customerId = input.customerId ?? null;
      let customerName = input.receivedFrom?.trim() || 'Customer';

      if (customerId) {
        const cust = await assertTenantOwned(
          tx.customer.findFirst({ where: { id: customerId, companyId } }),
          'Customer',
          customerId
        );
        customerName = input.receivedFrom?.trim() || cust.name;
      }

      let linkedInvoice = null;
      if (input.invoiceId) {
        linkedInvoice = await assertTenantOwned(
          tx.invoice.findFirst({
            where: { id: input.invoiceId, companyId },
            include: { customer: true },
          }),
          'Invoice',
          input.invoiceId
        );
        if (linkedInvoice.status === 'CANCELLED') {
          throw new BadRequestError(`Cannot issue Receipt Voucher against cancelled invoice ${linkedInvoice.invoiceNumber}.`);
        }
        if (customerId && linkedInvoice.customerId && linkedInvoice.customerId !== customerId) {
          throw new BadRequestError('Receipt Voucher customer does not match the selected Invoice customer.');
        }
        customerId = customerId ?? linkedInvoice.customerId;
        customerName = input.receivedFrom?.trim() || linkedInvoice.customer?.name || customerName;

        const invTotal = new Decimal(linkedInvoice.total.toString());
        const invPaid = new Decimal(linkedInvoice.amountPaid.toString());
        const invCredited = new Decimal((linkedInvoice.creditedAmount ?? 0).toString());
        const remaining = BHDDecimal.roundBHD(invTotal.sub(invPaid).sub(invCredited));

        if (amountDec.gt(remaining)) {
          throw new BadRequestError(
            `Receipt Voucher amount (${amountDec.toFixed(3)} BHD) exceeds remaining balance due on ${linkedInvoice.invoiceNumber} (${remaining.toFixed(3)} BHD).`
          );
        }

        const newPaid = BHDDecimal.roundBHD(invPaid.add(amountDec));
        const newStatus = newPaid.add(invCredited).gte(invTotal) ? 'PAID' : 'PARTIALLY_PAID';
        await tx.invoice.update({
          where: { id: linkedInvoice.id },
          data: {
            amountPaid: newPaid.toNumber(),
            status: newStatus,
          },
        });
      }

      const voucherNumber = await VouchersService.getNextVoucherNumber(companyId, 'RECEIPT_VOUCHER', tx);
      const issueDate = input.issueDate ? new Date(input.issueDate) : new Date();

      const split = VouchersService.resolveCashBankSplit(
        input.paymentMethod,
        amountDec,
        input.cashAmount,
        input.bankAmount,
        'DEBIT',
        `Receipt ${voucherNumber} from ${customerName}`
      );

      const journalLines = [
        ...split.lines,
        {
          accountCode: '1200', // Accounts Receivable
          debit: new Decimal(0),
          credit: amountDec,
          description: linkedInvoice
            ? `Receipt ${voucherNumber} settling ${linkedInvoice.invoiceNumber}`
            : `Receipt ${voucherNumber} on account from ${customerName}`,
        },
      ];

      const journalEntry = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Receipt Voucher ${voucherNumber}: ${customerName}`,
          referenceType: 'RECEIPT_VOUCHER',
          transactionDate: issueDate,
          lines: journalLines,
        },
        tx
      );

      const voucher = await tx.receiptVoucher.create({
        data: {
          ...(overrideId ? { id: overrideId } : {}),
          companyId,
          voucherNumber,
          customerId,
          invoiceId: linkedInvoice?.id ?? null,
          issueDate,
          paymentMethod: input.paymentMethod,
          cashAmount: split.cashShare.toNumber(),
          bankAmount: split.bankShare.toNumber(),
          amount: amountDec.toNumber(),
          receivedFrom: customerName,
          reference: input.reference || null,
          notes: input.notes || null,
          status: 'POSTED',
          journalEntryId: journalEntry.id,
          createdById: userId,
        },
        include: {
          customer: true,
          invoice: { select: { id: true, invoiceNumber: true, total: true, status: true } },
          journalEntry: { select: { id: true, entryNumber: true } },
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'RECEIPT_VOUCHER_CREATED',
          entityType: 'ReceiptVoucher',
          entityId: voucher.id,
          newState: {
            voucherNumber: voucher.voucherNumber,
            amount: voucher.amount,
            paymentMethod: voucher.paymentMethod,
            invoiceId: voucher.invoiceId,
          },
        },
      });

      return voucher;
    });
  }

  /**
   * Issue a standardized Payment Voucher (`PV-YYYY-XXXX`) and post Dr AP (2010) / Expense -> Cr Cash/Bank.
   * If linked to a PurchaseBill, updates `paidAmount` & status atomically inside the same transaction.
   */
  static async createPaymentVoucher(
    companyId: string,
    userId: string,
    input: CreatePaymentVoucherInput,
    overrideId?: string
  ) {
    const amountDec = BHDDecimal.roundBHD(input.amount);
    if (amountDec.lte(0)) {
      throw new BadRequestError('Payment Voucher amount must be positive.');
    }

    return rawPrisma.$transaction(async (tx) => {
      let supplierId = input.supplierId ?? null;
      let payeeName = input.paidTo?.trim() || 'Supplier';

      if (supplierId) {
        const sup = await assertTenantOwned(
          tx.supplier.findFirst({ where: { id: supplierId, companyId } }),
          'Supplier',
          supplierId
        );
        payeeName = input.paidTo?.trim() || sup.name;
      }

      let debitAccountCode = '2010'; // Default Accounts Payable
      if (input.expenseAccountId) {
        const acc = await assertTenantOwned(
          tx.account.findFirst({ where: { id: input.expenseAccountId, companyId } }),
          'Expense Account',
          input.expenseAccountId
        );
        debitAccountCode = acc.code;
      }

      let linkedBill = null;
      if (input.billId) {
        linkedBill = await assertTenantOwned(
          tx.purchaseBill.findFirst({
            where: { id: input.billId, companyId },
            include: { supplier: true },
          }),
          'PurchaseBill',
          input.billId
        );
        if (linkedBill.status === 'CANCELLED') {
          throw new BadRequestError(`Cannot issue Payment Voucher against cancelled bill ${linkedBill.billNumber}.`);
        }
        if (supplierId && linkedBill.supplierId !== supplierId) {
          throw new BadRequestError('Payment Voucher supplier does not match the selected Purchase Bill supplier.');
        }
        supplierId = linkedBill.supplierId;
        payeeName = input.paidTo?.trim() || linkedBill.supplier.name;
        debitAccountCode = '2010'; // Discharging AP balance on bill

        const billTotal = new Decimal(linkedBill.totalAmount.toString());
        const billPaid = new Decimal(linkedBill.paidAmount.toString());
        const billCredited = new Decimal((linkedBill.creditedAmount ?? 0).toString());
        const remaining = BHDDecimal.roundBHD(billTotal.sub(billPaid).sub(billCredited));

        if (amountDec.gt(remaining)) {
          throw new BadRequestError(
            `Payment Voucher amount (${amountDec.toFixed(3)} BHD) exceeds remaining payable on ${linkedBill.billNumber} (${remaining.toFixed(3)} BHD).`
          );
        }

        const newPaid = BHDDecimal.roundBHD(billPaid.add(amountDec));
        const newStatus = newPaid.add(billCredited).gte(billTotal) ? 'PAID' : 'PENDING';
        await tx.purchaseBill.update({
          where: { id: linkedBill.id },
          data: {
            paidAmount: newPaid.toNumber(),
            status: newStatus,
          },
        });
      }

      const voucherNumber = await VouchersService.getNextVoucherNumber(companyId, 'PAYMENT_VOUCHER', tx);
      const issueDate = input.issueDate ? new Date(input.issueDate) : new Date();

      const split = VouchersService.resolveCashBankSplit(
        input.paymentMethod,
        amountDec,
        input.cashAmount,
        input.bankAmount,
        'CREDIT',
        `Payment ${voucherNumber} to ${payeeName}`
      );

      const journalLines = [
        {
          accountCode: debitAccountCode,
          debit: amountDec,
          credit: new Decimal(0),
          description: linkedBill
            ? `Payment ${voucherNumber} discharging ${linkedBill.billNumber}`
            : `Payment ${voucherNumber} to ${payeeName}`,
        },
        ...split.lines,
      ];

      const journalEntry = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Payment Voucher ${voucherNumber}: ${payeeName}`,
          referenceType: 'PAYMENT_VOUCHER',
          transactionDate: issueDate,
          lines: journalLines,
        },
        tx
      );

      const voucher = await tx.paymentVoucher.create({
        data: {
          ...(overrideId ? { id: overrideId } : {}),
          companyId,
          voucherNumber,
          supplierId,
          billId: linkedBill?.id ?? null,
          expenseAccountId: input.expenseAccountId || null,
          issueDate,
          paymentMethod: input.paymentMethod,
          cashAmount: split.cashShare.toNumber(),
          bankAmount: split.bankShare.toNumber(),
          amount: amountDec.toNumber(),
          paidTo: payeeName,
          reference: input.reference || null,
          notes: input.notes || null,
          status: 'POSTED',
          journalEntryId: journalEntry.id,
          createdById: userId,
        },
        include: {
          supplier: true,
          bill: { select: { id: true, billNumber: true, totalAmount: true, status: true } },
          expenseAccount: { select: { id: true, code: true, name: true } },
          journalEntry: { select: { id: true, entryNumber: true } },
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PAYMENT_VOUCHER_CREATED',
          entityType: 'PaymentVoucher',
          entityId: voucher.id,
          newState: {
            voucherNumber: voucher.voucherNumber,
            amount: voucher.amount,
            paymentMethod: voucher.paymentMethod,
            billId: voucher.billId,
          },
        },
      });

      return voucher;
    });
  }

  /**
   * List Receipt & Payment Vouchers scoped to the tenant company.
   */
  static async listVouchers(
    companyId: string,
    filters: {
      customerId?: string;
      supplierId?: string;
      invoiceId?: string;
      billId?: string;
      status?: VoucherStatus;
      limit: number;
      offset: number;
    }
  ) {
    const rvWhere: Prisma.ReceiptVoucherWhereInput = { companyId };
    if (filters.customerId) rvWhere.customerId = filters.customerId;
    if (filters.invoiceId) rvWhere.invoiceId = filters.invoiceId;
    if (filters.status) rvWhere.status = filters.status;

    const pvWhere: Prisma.PaymentVoucherWhereInput = { companyId };
    if (filters.supplierId) pvWhere.supplierId = filters.supplierId;
    if (filters.billId) pvWhere.billId = filters.billId;
    if (filters.status) pvWhere.status = filters.status;

    const [receiptVouchers, paymentVouchers] = await Promise.all([
      rawPrisma.receiptVoucher.findMany({
        where: rvWhere,
        include: {
          customer: true,
          invoice: { select: { id: true, invoiceNumber: true, total: true, status: true } },
          journalEntry: { select: { id: true, entryNumber: true } },
        },
        orderBy: { createdAt: 'desc' },
        take: filters.limit,
        skip: filters.offset,
      }),
      rawPrisma.paymentVoucher.findMany({
        where: pvWhere,
        include: {
          supplier: true,
          bill: { select: { id: true, billNumber: true, totalAmount: true, status: true } },
          expenseAccount: { select: { id: true, code: true, name: true } },
          journalEntry: { select: { id: true, entryNumber: true } },
        },
        orderBy: { createdAt: 'desc' },
        take: filters.limit,
        skip: filters.offset,
      }),
    ]);

    return { receiptVouchers, paymentVouchers };
  }

  static async getReceiptVoucherById(companyId: string, id: string) {
    return assertTenantOwned(
      rawPrisma.receiptVoucher.findFirst({
        where: { id, companyId },
        include: {
          customer: true,
          invoice: { select: { id: true, invoiceNumber: true, total: true, status: true } },
          journalEntry: { select: { id: true, entryNumber: true } },
        },
      }),
      'ReceiptVoucher',
      id
    );
  }

  static async getPaymentVoucherById(companyId: string, id: string) {
    return assertTenantOwned(
      rawPrisma.paymentVoucher.findFirst({
        where: { id, companyId },
        include: {
          supplier: true,
          bill: { select: { id: true, billNumber: true, totalAmount: true, status: true } },
          expenseAccount: { select: { id: true, code: true, name: true } },
          journalEntry: { select: { id: true, entryNumber: true } },
        },
      }),
      'PaymentVoucher',
      id
    );
  }

  /**
   * Void a Receipt Voucher with compensating GL reversal and invoice balance restoration.
   */
  static async voidReceiptVoucher(companyId: string, userId: string, id: string, reason?: string) {
    return rawPrisma.$transaction(async (tx) => {
      const voucher = await assertTenantOwned(
        tx.receiptVoucher.findFirst({ where: { id, companyId } }),
        'ReceiptVoucher',
        id
      );

      if (voucher.status === 'VOID') {
        throw new BadRequestError(`Receipt Voucher ${voucher.voucherNumber} is already voided.`);
      }

      if (voucher.invoiceId) {
        const inv = await tx.invoice.findFirst({ where: { id: voucher.invoiceId, companyId } });
        if (inv) {
          const prevPaid = new Decimal(inv.amountPaid.toString());
          const credited = new Decimal((inv.creditedAmount ?? 0).toString());
          const total = new Decimal(inv.total.toString());
          const restoredPaid = Decimal.max(0, BHDDecimal.roundBHD(prevPaid.sub(voucher.amount.toString())));
          const restoredStatus =
            restoredPaid.add(credited).gte(total)
              ? 'PAID'
              : restoredPaid.add(credited).gt(0)
                ? 'PARTIALLY_PAID'
                : 'ISSUED';
          await tx.invoice.update({
            where: { id: inv.id },
            data: { amountPaid: restoredPaid.toNumber(), status: restoredStatus },
          });
        }
      }

      if (voucher.journalEntryId) {
        await JournalService.reverseEntryInTx(
          tx,
          companyId,
          userId,
          voucher.journalEntryId,
          reason || `Voided Receipt Voucher ${voucher.voucherNumber}`
        );
      }

      const voided = await tx.receiptVoucher.update({
        where: { id: voucher.id },
        data: { status: 'VOID' },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'RECEIPT_VOUCHER_VOIDED',
          entityType: 'ReceiptVoucher',
          entityId: voucher.id,
          previousState: { status: 'POSTED', amount: voucher.amount },
          newState: { status: 'VOID', reason: reason || null },
        },
      });

      return voided;
    });
  }

  /**
   * Void a Payment Voucher with compensating GL reversal and bill balance restoration.
   */
  static async voidPaymentVoucher(companyId: string, userId: string, id: string, reason?: string) {
    return rawPrisma.$transaction(async (tx) => {
      const voucher = await assertTenantOwned(
        tx.paymentVoucher.findFirst({ where: { id, companyId } }),
        'PaymentVoucher',
        id
      );

      if (voucher.status === 'VOID') {
        throw new BadRequestError(`Payment Voucher ${voucher.voucherNumber} is already voided.`);
      }

      if (voucher.billId) {
        const bill = await tx.purchaseBill.findFirst({ where: { id: voucher.billId, companyId } });
        if (bill) {
          const prevPaid = new Decimal(bill.paidAmount.toString());
          const credited = new Decimal((bill.creditedAmount ?? 0).toString());
          const total = new Decimal(bill.totalAmount.toString());
          const restoredPaid = Decimal.max(0, BHDDecimal.roundBHD(prevPaid.sub(voucher.amount.toString())));
          const restoredStatus = restoredPaid.add(credited).gte(total) ? 'PAID' : 'PENDING';
          await tx.purchaseBill.update({
            where: { id: bill.id },
            data: { paidAmount: restoredPaid.toNumber(), status: restoredStatus },
          });
        }
      }

      if (voucher.journalEntryId) {
        await JournalService.reverseEntryInTx(
          tx,
          companyId,
          userId,
          voucher.journalEntryId,
          reason || `Voided Payment Voucher ${voucher.voucherNumber}`
        );
      }

      const voided = await tx.paymentVoucher.update({
        where: { id: voucher.id },
        data: { status: 'VOID' },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PAYMENT_VOUCHER_VOIDED',
          entityType: 'PaymentVoucher',
          entityId: voucher.id,
          previousState: { status: 'POSTED', amount: voucher.amount },
          newState: { status: 'VOID', reason: reason || null },
        },
      });

      return voided;
    });
  }
}
