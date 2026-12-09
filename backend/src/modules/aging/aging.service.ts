import Decimal from 'decimal.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';

export interface AgingBuckets {
  current: number;
  days1To30: number;
  days31To60: number;
  days61To90: number;
  days91Plus: number;
}

function emptyBuckets(): {
  current: Decimal;
  days1To30: Decimal;
  days31To60: Decimal;
  days61To90: Decimal;
  days91Plus: Decimal;
} {
  return {
    current: new Decimal(0),
    days1To30: new Decimal(0),
    days31To60: new Decimal(0),
    days61To90: new Decimal(0),
    days91Plus: new Decimal(0),
  };
}

function toUtcDayMs(d: Date): number {
  return Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate());
}

function parseAsOfEndOfDay(asOfDateStr?: string): { cutOffEnd: Date; cutOffStr: string; asOfDayMs: number } {
  const base = asOfDateStr && !isNaN(Date.parse(asOfDateStr))
    ? new Date(asOfDateStr)
    : new Date();
  const y = base.getUTCFullYear();
  const m = base.getUTCMonth();
  const d = base.getUTCDate();
  const cutOffEnd = new Date(Date.UTC(y, m, d, 23, 59, 59, 999));
  const cutOffStr = cutOffEnd.toISOString().split('T')[0];
  return { cutOffEnd, cutOffStr, asOfDayMs: Date.UTC(y, m, d) };
}

function classifyBucket(
  dueDate: Date | null,
  asOfDayMs: number,
  isNoDueDate: boolean
): { bucket: keyof AgingBuckets; daysPastDue: number } {
  if (isNoDueDate || !dueDate) {
    return { bucket: 'current', daysPastDue: 0 };
  }
  const daysPastDue = Math.floor((asOfDayMs - toUtcDayMs(dueDate)) / 86_400_000);
  if (daysPastDue <= 0) return { bucket: 'current', daysPastDue: 0 };
  if (daysPastDue <= 30) return { bucket: 'days1To30', daysPastDue };
  if (daysPastDue <= 60) return { bucket: 'days31To60', daysPastDue };
  if (daysPastDue <= 90) return { bucket: 'days61To90', daysPastDue };
  return { bucket: 'days91Plus', daysPastDue };
}

function finalizeBuckets(b: ReturnType<typeof emptyBuckets>): AgingBuckets {
  return {
    current: BHDDecimal.roundBHD(b.current).toNumber(),
    days1To30: BHDDecimal.roundBHD(b.days1To30).toNumber(),
    days31To60: BHDDecimal.roundBHD(b.days31To60).toNumber(),
    days61To90: BHDDecimal.roundBHD(b.days61To90).toNumber(),
    days91Plus: BHDDecimal.roundBHD(b.days91Plus).toNumber(),
  };
}

/**
 * Reconstructs Receivables (AR 1200) and Payables (AP 2010) Aging Reports
 * historically as of any `asOfDate`, keeping Unapplied Credits/Receipts separate
 * and reconciling open documents against GL control accounts.
 */
export class AgingService {
  /**
   * Computes Receivables Aging Summary (and optional Party drill-down) as of `asOfDate`.
   */
  static async getReceivablesAging(
    companyId: string,
    opts?: { asOfDate?: string; partyId?: string; branchId?: string }
  ) {
    const { cutOffEnd, cutOffStr, asOfDayMs } = parseAsOfEndOfDay(opts?.asOfDate);

    if (opts?.partyId) {
      const exists = await rawPrisma.party.findFirst({ where: { id: opts.partyId, companyId } });
      if (!exists) throw new NotFoundError('Party', opts.partyId);
    }

    const [
      customerParties,
      invoices,
      receiptAllocs,
      creditNotes,
      creditNoteRefunds,
      receiptVouchers,
      arAccount,
      arPartyLedgerSums,
    ] = await Promise.all([
      rawPrisma.party.findMany({
        where: {
          companyId,
          customerProfile: { isNot: null },
          ...(opts?.partyId ? { id: opts.partyId } : {}),
        },
        include: {
          customerProfile: true,
          customers: { select: { id: true } },
          ledgers: { where: { ledgerType: 'CUSTOMER' }, take: 1 },
        },
        orderBy: { name: 'asc' },
      }),
      rawPrisma.invoice.findMany({
        where: {
          companyId,
          status: { notIn: ['DRAFT', 'CANCELLED'] },
          issueDate: { lte: cutOffEnd },
        },
        include: {
          customer: { select: { id: true, name: true, partyId: true } },
          sale: { include: { payments: { select: { paymentMethod: true } } } },
        },
        orderBy: { issueDate: 'asc' },
      }),
      rawPrisma.receiptAllocation.findMany({
        where: {
          companyId,
          allocationDate: { lte: cutOffEnd },
        },
        select: { invoiceId: true, receiptVoucherId: true, creditNoteId: true, amount: true },
      }),
      rawPrisma.creditNote.findMany({
        where: {
          companyId,
          status: { not: 'VOID' },
          issueDate: { lte: cutOffEnd },
        },
        include: { customer: { select: { id: true, partyId: true } } },
      }),
      rawPrisma.journalEntry.findMany({
        where: {
          companyId,
          referenceType: 'CREDIT_NOTE_REFUND',
          status: { in: ['POSTED', 'REVERSED'] },
          transactionDate: { lte: cutOffEnd },
        },
        include: { lines: { where: { account: { code: '1200' } }, select: { debit: true } } },
      }),
      rawPrisma.receiptVoucher.findMany({
        where: {
          companyId,
          status: 'POSTED',
          customerId: { not: null },
          issueDate: { lte: cutOffEnd },
        },
        include: { customer: { select: { id: true, partyId: true } } },
      }),
      rawPrisma.account.findFirst({ where: { companyId, code: '1200' } }),
      rawPrisma.journalLine.groupBy({
        by: ['partyLedgerId'],
        where: {
          partyLedger: { companyId, ledgerType: 'CUSTOMER' },
          journalEntry: { companyId, status: { in: ['POSTED', 'REVERSED'] }, transactionDate: { lte: cutOffEnd } },
        },
        _sum: { debit: true, credit: true },
      }),
    ]);

    const glArAgg = arAccount
      ? await rawPrisma.journalLine.aggregate({
          where: {
            accountId: arAccount.id,
            journalEntry: { companyId, status: { in: ['POSTED', 'REVERSED'] }, transactionDate: { lte: cutOffEnd } },
          },
          _sum: { debit: true, credit: true },
        })
      : { _sum: { debit: 0, credit: 0 } };

    const glControlBalance = BHDDecimal.roundBHD(
      new Decimal((glArAgg._sum.debit ?? 0).toString()).sub((glArAgg._sum.credit ?? 0).toString())
    ).toNumber();

    const subledgerBalanceByLedgerId = new Map<string, Decimal>();
    let subledgerTotalDec = new Decimal(0);
    for (const row of arPartyLedgerSums) {
      if (!row.partyLedgerId) continue;
      const net = BHDDecimal.roundBHD(
        new Decimal((row._sum.debit ?? 0).toString()).sub((row._sum.credit ?? 0).toString())
      );
      subledgerBalanceByLedgerId.set(row.partyLedgerId, net);
      subledgerTotalDec = subledgerTotalDec.add(net);
    }

    // Index allocations by invoice, voucher, and credit note
    const allocSumByInvoice = new Map<string, Decimal>();
    const hasAnyAllocForInvoice = new Set<string>();
    const allocSumByVoucher = new Map<string, Decimal>();
    const allocSumByCn = new Map<string, Decimal>();

    for (const a of receiptAllocs) {
      const amt = new Decimal(a.amount.toString());
      allocSumByInvoice.set(a.invoiceId, (allocSumByInvoice.get(a.invoiceId) ?? new Decimal(0)).add(amt));
      hasAnyAllocForInvoice.add(a.invoiceId);
      if (a.receiptVoucherId) {
        allocSumByVoucher.set(a.receiptVoucherId, (allocSumByVoucher.get(a.receiptVoucherId) ?? new Decimal(0)).add(amt));
      }
      if (a.creditNoteId) {
        allocSumByCn.set(a.creditNoteId, (allocSumByCn.get(a.creditNoteId) ?? new Decimal(0)).add(amt));
      }
    }

    const cnRefundsById = new Map<string, Decimal>();
    for (const je of creditNoteRefunds) {
      if (!je.referenceId) continue;
      const amt = je.lines.reduce((s, l) => s.add(new Decimal(l.debit.toString())), new Decimal(0));
      cnRefundsById.set(je.referenceId, (cnRefundsById.get(je.referenceId) ?? new Decimal(0)).add(amt));
    }

    const partyByCustomerId = new Map<string, string>();
    for (const p of customerParties) {
      for (const c of p.customers) {
        partyByCustomerId.set(c.id, p.id);
      }
    }

    const rowMap = new Map<
      string,
      {
        partyId: string;
        partyName: string;
        partyType: string;
        ledgerCode: string | null;
        buckets: ReturnType<typeof emptyBuckets>;
        totalOutstanding: Decimal;
        unappliedCredits: Decimal;
        missingDueDateCount: number;
        ledgerBalance: number;
        documents: any[];
        unappliedItems: any[];
      }
    >();

    for (const p of customerParties) {
      const arLedger = p.ledgers[0] ?? null;
      const subBal = arLedger ? subledgerBalanceByLedgerId.get(arLedger.id)?.toNumber() ?? 0 : 0;
      rowMap.set(p.id, {
        partyId: p.id,
        partyName: p.name,
        partyType: p.partyType,
        ledgerCode: arLedger?.code ?? null,
        buckets: emptyBuckets(),
        totalOutstanding: new Decimal(0),
        unappliedCredits: new Decimal(0),
        missingDueDateCount: 0,
        ledgerBalance: subBal,
        documents: [],
        unappliedItems: [],
      });
    }

    for (const inv of invoices) {
      const pid = inv.customer?.partyId ?? (inv.customerId ? partyByCustomerId.get(inv.customerId) : undefined);
      if (opts?.partyId && pid !== opts.partyId) continue;

      const invTotal = BHDDecimal.roundBHD(new Decimal(inv.total.toString()));
      // Immediate POS cash/card checkouts (no CREDIT sale payment) settled at checkout
      const isImmediatePosPaid =
        Boolean(inv.saleId) &&
        inv.status === 'PAID' &&
        !(inv.sale?.payments.some((pm) => pm.paymentMethod === 'CREDIT'));

      let settled: Decimal;
      if (isImmediatePosPaid) {
        settled = invTotal;
      } else if (hasAnyAllocForInvoice.has(inv.id)) {
        settled = BHDDecimal.roundBHD(allocSumByInvoice.get(inv.id) ?? new Decimal(0));
      } else {
        // Fallback when no allocation rows exist on legacy unmigrated rows at current date
        const nowEnd = parseAsOfEndOfDay().cutOffEnd;
        settled =
          cutOffEnd.getTime() >= nowEnd.getTime()
            ? BHDDecimal.roundBHD(new Decimal(inv.amountPaid.toString()).add(inv.creditedAmount.toString()))
            : new Decimal(0);
      }

      if (settled.lt(0)) settled = new Decimal(0);
      const outstanding = BHDDecimal.roundBHD(Decimal.max(0, invTotal.sub(settled)));
      if (outstanding.lte(0)) continue;

      const isNoDueDate = inv.paymentTerms === 'NO_DUE_DATE';
      const { bucket, daysPastDue } = classifyBucket(inv.dueDate, asOfDayMs, isNoDueDate);

      if (pid && rowMap.has(pid)) {
        const entry = rowMap.get(pid)!;
        entry.buckets[bucket] = entry.buckets[bucket].add(outstanding);
        entry.totalOutstanding = entry.totalOutstanding.add(outstanding);
        if (isNoDueDate) entry.missingDueDateCount += 1;
        entry.documents.push({
          id: inv.id,
          documentType: 'INVOICE',
          documentNumber: inv.invoiceNumber,
          issueDate: inv.issueDate,
          dueDate: inv.dueDate,
          paymentTerms: inv.paymentTerms,
          missingDueDate: isNoDueDate,
          totalAmount: invTotal.toNumber(),
          settledAsOf: BHDDecimal.roundBHD(settled).toNumber(),
          outstandingAmount: outstanding.toNumber(),
          daysPastDue,
          bucket,
          status: inv.status,
        });
      }
    }

    // Track Unapplied Credit Notes cleanly (never mixed into invoice overdue buckets)
    for (const cn of creditNotes) {
      const pid = cn.customer?.partyId ?? (cn.customerId ? partyByCustomerId.get(cn.customerId) : undefined);
      if (!pid || !rowMap.has(pid)) continue;
      const total = BHDDecimal.roundBHD(new Decimal(cn.totalAmount.toString()));
      const allocApplied = allocSumByCn.get(cn.id) ?? new Decimal(0);
      const refunded = cnRefundsById.get(cn.id) ?? new Decimal(0);
      const unapplied = BHDDecimal.roundBHD(Decimal.max(0, total.sub(allocApplied).sub(refunded)));
      if (unapplied.lte(0)) continue;

      const entry = rowMap.get(pid)!;
      entry.unappliedCredits = entry.unappliedCredits.add(unapplied);
      entry.unappliedItems.push({
        id: cn.id,
        documentType: 'CREDIT_NOTE',
        documentNumber: cn.creditNoteNumber,
        issueDate: cn.issueDate,
        totalAmount: total.toNumber(),
        unappliedAmount: unapplied.toNumber(),
      });
    }

    // Track Unapplied Receipt Vouchers (on-account customer advances / partial allocations)
    for (const rv of receiptVouchers) {
      const pid = rv.customer?.partyId ?? (rv.customerId ? partyByCustomerId.get(rv.customerId) : undefined);
      if (!pid || !rowMap.has(pid)) continue;
      const total = BHDDecimal.roundBHD(new Decimal(rv.amount.toString()));
      const allocUsed = allocSumByVoucher.get(rv.id) ?? new Decimal(0);
      const unapplied = BHDDecimal.roundBHD(Decimal.max(0, total.sub(allocUsed)));
      if (unapplied.lte(0)) continue;

      const entry = rowMap.get(pid)!;
      entry.unappliedCredits = entry.unappliedCredits.add(unapplied);
      entry.unappliedItems.push({
        id: rv.id,
        documentType: 'RECEIPT_VOUCHER',
        documentNumber: rv.voucherNumber,
        issueDate: rv.issueDate,
        totalAmount: total.toNumber(),
        unappliedAmount: unapplied.toNumber(),
      });
    }

    const grandBuckets = emptyBuckets();
    let grandOutstanding = new Decimal(0);
    let grandUnapplied = new Decimal(0);
    let totalMissingDueDateCount = 0;

    const rows = Array.from(rowMap.values())
      .map((r) => {
        grandBuckets.current = grandBuckets.current.add(r.buckets.current);
        grandBuckets.days1To30 = grandBuckets.days1To30.add(r.buckets.days1To30);
        grandBuckets.days31To60 = grandBuckets.days31To60.add(r.buckets.days31To60);
        grandBuckets.days61To90 = grandBuckets.days61To90.add(r.buckets.days61To90);
        grandBuckets.days91Plus = grandBuckets.days91Plus.add(r.buckets.days91Plus);
        grandOutstanding = grandOutstanding.add(r.totalOutstanding);
        grandUnapplied = grandUnapplied.add(r.unappliedCredits);
        totalMissingDueDateCount += r.missingDueDateCount;

        const outNum = BHDDecimal.roundBHD(r.totalOutstanding).toNumber();
        const unapNum = BHDDecimal.roundBHD(r.unappliedCredits).toNumber();
        return {
          partyId: r.partyId,
          partyName: r.partyName,
          partyType: r.partyType,
          ledgerCode: r.ledgerCode,
          buckets: finalizeBuckets(r.buckets),
          totalOutstanding: outNum,
          unappliedCredits: unapNum,
          netReceivablePosition: BHDDecimal.roundBHD(r.totalOutstanding.sub(r.unappliedCredits)).toNumber(),
          ledgerBalance: r.ledgerBalance,
          missingDueDateCount: r.missingDueDateCount,
          ...(opts?.partyId ? { documents: r.documents, unappliedItems: r.unappliedItems } : {}),
        };
      })
      .filter((r) => opts?.partyId || r.totalOutstanding > 0 || r.unappliedCredits > 0 || r.ledgerBalance !== 0);

    const netAgingReceivable = BHDDecimal.roundBHD(grandOutstanding.sub(grandUnapplied)).toNumber();
    const subledgerTotal = BHDDecimal.roundBHD(subledgerTotalDec).toNumber();

    return {
      reportType: 'RECEIVABLES_AGING',
      asOfDate: cutOffStr,
      branchId: opts?.branchId ?? null,
      summary: {
        buckets: finalizeBuckets(grandBuckets),
        totalOutstanding: BHDDecimal.roundBHD(grandOutstanding).toNumber(),
        totalUnappliedCredits: BHDDecimal.roundBHD(grandUnapplied).toNumber(),
        netReceivablePosition: netAgingReceivable,
        missingDueDateCount: totalMissingDueDateCount,
      },
      reconciliation: {
        glControlCode: '1200',
        glControlBalance: glControlBalance,
        subledgerBalance: subledgerTotal,
        agingNetBalance: netAgingReceivable,
        glVsSubledgerDifference: BHDDecimal.roundBHD(new Decimal(glControlBalance).sub(subledgerTotal)).toNumber(),
        glVsAgingDifference: BHDDecimal.roundBHD(new Decimal(glControlBalance).sub(netAgingReceivable)).toNumber(),
      },
      parties: rows,
    };
  }

  /**
   * Computes Payables Aging Summary (and optional Party drill-down) as of `asOfDate`.
   */
  static async getPayablesAging(
    companyId: string,
    opts?: { asOfDate?: string; partyId?: string; branchId?: string }
  ) {
    const { cutOffEnd, cutOffStr, asOfDayMs } = parseAsOfEndOfDay(opts?.asOfDate);

    if (opts?.partyId) {
      const exists = await rawPrisma.party.findFirst({ where: { id: opts.partyId, companyId } });
      if (!exists) throw new NotFoundError('Party', opts.partyId);
    }

    const [
      supplierParties,
      bills,
      creditExpenses,
      paymentAllocs,
      vendorCredits,
      vendorCreditRefunds,
      paymentVouchers,
      apAccount,
      apPartyLedgerSums,
    ] = await Promise.all([
      rawPrisma.party.findMany({
        where: {
          companyId,
          supplierProfile: { isNot: null },
          ...(opts?.partyId ? { id: opts.partyId } : {}),
        },
        include: {
          supplierProfile: true,
          suppliers: { select: { id: true } },
          ledgers: { where: { ledgerType: 'SUPPLIER' }, take: 1 },
        },
        orderBy: { name: 'asc' },
      }),
      rawPrisma.purchaseBill.findMany({
        where: {
          companyId,
          status: { notIn: ['DRAFT', 'CANCELLED'] },
          billDate: { lte: cutOffEnd },
        },
        include: {
          supplier: { select: { id: true, name: true, partyId: true } },
        },
        orderBy: { billDate: 'asc' },
      }),
      rawPrisma.expense.findMany({
        where: {
          companyId,
          paymentMethod: 'CREDIT',
          expenseDate: { lte: cutOffEnd },
        },
        include: {
          supplier: { select: { id: true, name: true, partyId: true } },
          category: { select: { name: true } },
        },
        orderBy: { expenseDate: 'asc' },
      }),
      rawPrisma.paymentAllocation.findMany({
        where: {
          companyId,
          allocationDate: { lte: cutOffEnd },
        },
        select: { purchaseBillId: true, expenseId: true, paymentVoucherId: true, vendorCreditId: true, amount: true },
      }),
      rawPrisma.vendorCredit.findMany({
        where: {
          companyId,
          status: { not: 'VOID' },
          issueDate: { lte: cutOffEnd },
        },
        include: { supplier: { select: { id: true, partyId: true } } },
      }),
      rawPrisma.journalEntry.findMany({
        where: {
          companyId,
          referenceType: 'VENDOR_CREDIT_REFUND',
          status: { in: ['POSTED', 'REVERSED'] },
          transactionDate: { lte: cutOffEnd },
        },
        include: { lines: { where: { account: { code: '2010' } }, select: { credit: true } } },
      }),
      rawPrisma.paymentVoucher.findMany({
        where: {
          companyId,
          status: 'POSTED',
          supplierId: { not: null },
          expenseAccountId: null,
          issueDate: { lte: cutOffEnd },
        },
        include: { supplier: { select: { id: true, partyId: true } } },
      }),
      rawPrisma.account.findFirst({ where: { companyId, code: '2010' } }),
      rawPrisma.journalLine.groupBy({
        by: ['partyLedgerId'],
        where: {
          partyLedger: { companyId, ledgerType: 'SUPPLIER' },
          journalEntry: { companyId, status: { in: ['POSTED', 'REVERSED'] }, transactionDate: { lte: cutOffEnd } },
        },
        _sum: { debit: true, credit: true },
      }),
    ]);

    const glApAgg = apAccount
      ? await rawPrisma.journalLine.aggregate({
          where: {
            accountId: apAccount.id,
            journalEntry: { companyId, status: { in: ['POSTED', 'REVERSED'] }, transactionDate: { lte: cutOffEnd } },
          },
          _sum: { debit: true, credit: true },
        })
      : { _sum: { debit: 0, credit: 0 } };

    const glControlBalance = BHDDecimal.roundBHD(
      new Decimal((glApAgg._sum.credit ?? 0).toString()).sub((glApAgg._sum.debit ?? 0).toString())
    ).toNumber();

    const subledgerBalanceByLedgerId = new Map<string, Decimal>();
    let subledgerTotalDec = new Decimal(0);
    for (const row of apPartyLedgerSums) {
      if (!row.partyLedgerId) continue;
      const net = BHDDecimal.roundBHD(
        new Decimal((row._sum.credit ?? 0).toString()).sub((row._sum.debit ?? 0).toString())
      );
      subledgerBalanceByLedgerId.set(row.partyLedgerId, net);
      subledgerTotalDec = subledgerTotalDec.add(net);
    }

    const allocSumByBill = new Map<string, Decimal>();
    const hasAnyAllocForBill = new Set<string>();
    const allocSumByExpense = new Map<string, Decimal>();
    const hasAnyAllocForExpense = new Set<string>();
    const allocSumByVoucher = new Map<string, Decimal>();
    const allocSumByVc = new Map<string, Decimal>();

    for (const a of paymentAllocs) {
      const amt = new Decimal(a.amount.toString());
      if (a.purchaseBillId) {
        allocSumByBill.set(a.purchaseBillId, (allocSumByBill.get(a.purchaseBillId) ?? new Decimal(0)).add(amt));
        hasAnyAllocForBill.add(a.purchaseBillId);
      }
      if (a.expenseId) {
        allocSumByExpense.set(a.expenseId, (allocSumByExpense.get(a.expenseId) ?? new Decimal(0)).add(amt));
        hasAnyAllocForExpense.add(a.expenseId);
      }
      if (a.paymentVoucherId) {
        allocSumByVoucher.set(a.paymentVoucherId, (allocSumByVoucher.get(a.paymentVoucherId) ?? new Decimal(0)).add(amt));
      }
      if (a.vendorCreditId) {
        allocSumByVc.set(a.vendorCreditId, (allocSumByVc.get(a.vendorCreditId) ?? new Decimal(0)).add(amt));
      }
    }

    const vcRefundsById = new Map<string, Decimal>();
    for (const je of vendorCreditRefunds) {
      if (!je.referenceId) continue;
      const amt = je.lines.reduce((s, l) => s.add(new Decimal(l.credit.toString())), new Decimal(0));
      vcRefundsById.set(je.referenceId, (vcRefundsById.get(je.referenceId) ?? new Decimal(0)).add(amt));
    }

    const partyBySupplierId = new Map<string, string>();
    for (const p of supplierParties) {
      for (const s of p.suppliers) {
        partyBySupplierId.set(s.id, p.id);
      }
    }

    const rowMap = new Map<
      string,
      {
        partyId: string;
        partyName: string;
        partyType: string;
        ledgerCode: string | null;
        buckets: ReturnType<typeof emptyBuckets>;
        totalOutstanding: Decimal;
        unappliedAdvances: Decimal;
        ledgerBalance: number;
        documents: any[];
        unappliedItems: any[];
      }
    >();

    for (const p of supplierParties) {
      const apLedger = p.ledgers[0] ?? null;
      const subBal = apLedger ? subledgerBalanceByLedgerId.get(apLedger.id)?.toNumber() ?? 0 : 0;
      rowMap.set(p.id, {
        partyId: p.id,
        partyName: p.name,
        partyType: p.partyType,
        ledgerCode: apLedger?.code ?? null,
        buckets: emptyBuckets(),
        totalOutstanding: new Decimal(0),
        unappliedAdvances: new Decimal(0),
        ledgerBalance: subBal,
        documents: [],
        unappliedItems: [],
      });
    }

    for (const bill of bills) {
      const pid = bill.supplier?.partyId ?? partyBySupplierId.get(bill.supplierId);
      if (opts?.partyId && pid !== opts.partyId) continue;

      const billTotal = BHDDecimal.roundBHD(new Decimal(bill.totalAmount.toString()));
      // Immediate Cash/Bank purchase bills did not touch 2010 AP
      const isImmediateCashBank = bill.paymentSource === 'CASH' || bill.paymentSource === 'BANK';

      let settled: Decimal;
      if (isImmediateCashBank) {
        settled = billTotal;
      } else if (hasAnyAllocForBill.has(bill.id)) {
        settled = BHDDecimal.roundBHD(allocSumByBill.get(bill.id) ?? new Decimal(0));
      } else {
        const nowEnd = parseAsOfEndOfDay().cutOffEnd;
        settled =
          cutOffEnd.getTime() >= nowEnd.getTime()
            ? BHDDecimal.roundBHD(new Decimal(bill.paidAmount.toString()).add(bill.creditedAmount.toString()))
            : new Decimal(0);
      }

      if (settled.lt(0)) settled = new Decimal(0);
      const outstanding = BHDDecimal.roundBHD(Decimal.max(0, billTotal.sub(settled)));
      if (outstanding.lte(0)) continue;

      const { bucket, daysPastDue } = classifyBucket(bill.dueDate, asOfDayMs, false);

      if (pid && rowMap.has(pid)) {
        const entry = rowMap.get(pid)!;
        entry.buckets[bucket] = entry.buckets[bucket].add(outstanding);
        entry.totalOutstanding = entry.totalOutstanding.add(outstanding);
        entry.documents.push({
          id: bill.id,
          documentType: 'PURCHASE_BILL',
          documentNumber: bill.billNumber,
          billDate: bill.billDate,
          dueDate: bill.dueDate,
          totalAmount: billTotal.toNumber(),
          settledAsOf: BHDDecimal.roundBHD(settled).toNumber(),
          outstandingAmount: outstanding.toNumber(),
          daysPastDue,
          bucket,
          status: bill.status,
        });
      }
    }

    for (const exp of creditExpenses) {
      if (!exp.supplierId) continue;
      const pid = exp.supplier?.partyId ?? partyBySupplierId.get(exp.supplierId);
      if (opts?.partyId && pid !== opts.partyId) continue;

      const expTotal = BHDDecimal.roundBHD(new Decimal(exp.total.toString()));
      let settled: Decimal;
      if (hasAnyAllocForExpense.has(exp.id)) {
        settled = BHDDecimal.roundBHD(allocSumByExpense.get(exp.id) ?? new Decimal(0));
      } else {
        const nowEnd = parseAsOfEndOfDay().cutOffEnd;
        settled =
          cutOffEnd.getTime() >= nowEnd.getTime()
            ? BHDDecimal.roundBHD(new Decimal(exp.paidAmount.toString()))
            : new Decimal(0);
      }

      if (settled.lt(0)) settled = new Decimal(0);
      const outstanding = BHDDecimal.roundBHD(Decimal.max(0, expTotal.sub(settled)));
      if (outstanding.lte(0)) continue;

      const { bucket, daysPastDue } = classifyBucket(exp.dueDate ?? exp.expenseDate, asOfDayMs, false);

      if (pid && rowMap.has(pid)) {
        const entry = rowMap.get(pid)!;
        entry.buckets[bucket] = entry.buckets[bucket].add(outstanding);
        entry.totalOutstanding = entry.totalOutstanding.add(outstanding);
        entry.documents.push({
          id: exp.id,
          documentType: 'EXPENSE',
          documentNumber: `${exp.category.name}: ${exp.description}`,
          billDate: exp.expenseDate,
          dueDate: exp.dueDate,
          totalAmount: expTotal.toNumber(),
          settledAsOf: BHDDecimal.roundBHD(settled).toNumber(),
          outstandingAmount: outstanding.toNumber(),
          daysPastDue,
          bucket,
          status: exp.status,
        });
      }
    }

    for (const vc of vendorCredits) {
      const pid = vc.supplier?.partyId ?? partyBySupplierId.get(vc.supplierId);
      if (!pid || !rowMap.has(pid)) continue;
      const total = BHDDecimal.roundBHD(new Decimal(vc.totalAmount.toString()));
      const allocApplied = allocSumByVc.get(vc.id) ?? new Decimal(0);
      const refunded = vcRefundsById.get(vc.id) ?? new Decimal(0);
      const unapplied = BHDDecimal.roundBHD(Decimal.max(0, total.sub(allocApplied).sub(refunded)));
      if (unapplied.lte(0)) continue;

      const entry = rowMap.get(pid)!;
      entry.unappliedAdvances = entry.unappliedAdvances.add(unapplied);
      entry.unappliedItems.push({
        id: vc.id,
        documentType: 'VENDOR_CREDIT',
        documentNumber: vc.creditNumber,
        issueDate: vc.issueDate,
        totalAmount: total.toNumber(),
        unappliedAmount: unapplied.toNumber(),
      });
    }

    for (const pv of paymentVouchers) {
      const pid = pv.supplier?.partyId ?? (pv.supplierId ? partyBySupplierId.get(pv.supplierId) : undefined);
      if (!pid || !rowMap.has(pid)) continue;
      const total = BHDDecimal.roundBHD(new Decimal(pv.amount.toString()));
      const allocUsed = allocSumByVoucher.get(pv.id) ?? new Decimal(0);
      const unapplied = BHDDecimal.roundBHD(Decimal.max(0, total.sub(allocUsed)));
      if (unapplied.lte(0)) continue;

      const entry = rowMap.get(pid)!;
      entry.unappliedAdvances = entry.unappliedAdvances.add(unapplied);
      entry.unappliedItems.push({
        id: pv.id,
        documentType: 'PAYMENT_VOUCHER',
        documentNumber: pv.voucherNumber,
        issueDate: pv.issueDate,
        totalAmount: total.toNumber(),
        unappliedAmount: unapplied.toNumber(),
      });
    }

    const grandBuckets = emptyBuckets();
    let grandOutstanding = new Decimal(0);
    let grandUnapplied = new Decimal(0);

    const rows = Array.from(rowMap.values())
      .map((r) => {
        grandBuckets.current = grandBuckets.current.add(r.buckets.current);
        grandBuckets.days1To30 = grandBuckets.days1To30.add(r.buckets.days1To30);
        grandBuckets.days31To60 = grandBuckets.days31To60.add(r.buckets.days31To60);
        grandBuckets.days61To90 = grandBuckets.days61To90.add(r.buckets.days61To90);
        grandBuckets.days91Plus = grandBuckets.days91Plus.add(r.buckets.days91Plus);
        grandOutstanding = grandOutstanding.add(r.totalOutstanding);
        grandUnapplied = grandUnapplied.add(r.unappliedAdvances);

        const outNum = BHDDecimal.roundBHD(r.totalOutstanding).toNumber();
        const unapNum = BHDDecimal.roundBHD(r.unappliedAdvances).toNumber();
        return {
          partyId: r.partyId,
          partyName: r.partyName,
          partyType: r.partyType,
          ledgerCode: r.ledgerCode,
          buckets: finalizeBuckets(r.buckets),
          totalOutstanding: outNum,
          unappliedAdvances: unapNum,
          netPayablePosition: BHDDecimal.roundBHD(r.totalOutstanding.sub(r.unappliedAdvances)).toNumber(),
          ledgerBalance: r.ledgerBalance,
          ...(opts?.partyId ? { documents: r.documents, unappliedItems: r.unappliedItems } : {}),
        };
      })
      .filter((r) => opts?.partyId || r.totalOutstanding > 0 || r.unappliedAdvances > 0 || r.ledgerBalance !== 0);

    const netAgingPayable = BHDDecimal.roundBHD(grandOutstanding.sub(grandUnapplied)).toNumber();
    const subledgerTotal = BHDDecimal.roundBHD(subledgerTotalDec).toNumber();

    return {
      reportType: 'PAYABLES_AGING',
      asOfDate: cutOffStr,
      branchId: opts?.branchId ?? null,
      summary: {
        buckets: finalizeBuckets(grandBuckets),
        totalOutstanding: BHDDecimal.roundBHD(grandOutstanding).toNumber(),
        totalUnappliedAdvances: BHDDecimal.roundBHD(grandUnapplied).toNumber(),
        netPayablePosition: netAgingPayable,
      },
      reconciliation: {
        glControlCode: '2010',
        glControlBalance: glControlBalance,
        subledgerBalance: subledgerTotal,
        agingNetBalance: netAgingPayable,
        glVsSubledgerDifference: BHDDecimal.roundBHD(new Decimal(glControlBalance).sub(subledgerTotal)).toNumber(),
        glVsAgingDifference: BHDDecimal.roundBHD(new Decimal(glControlBalance).sub(netAgingPayable)).toNumber(),
      },
      parties: rows,
    };
  }
}
