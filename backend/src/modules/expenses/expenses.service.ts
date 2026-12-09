import Decimal from 'decimal.js';
import { AccountCategory, DisbursementSource, NormalBalance, Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { ensureSystemControlAccountInTx } from '../../core/constants/bahrain-accounts.constant.js';
import {
  normalizeDisbursementSource,
  resolveCreditAccountForSource,
  validateAndEnsureFundingInTx,
} from '../../core/accounting/funding.util.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { JournalService } from '../accounting/journal.service.js';
import { PartiesService } from '../parties/parties.service.js';
import {
  CreateExpenseCategoryInput,
  CreateExpenseInput,
  CreateRecurringExpenseInput,
  RecordExpensePaymentInput,
  SettleReimbursementInput,
  UpdateExpenseInput,
  UpdateRecurringExpenseInput,
} from './expenses.schemas.js';

export class ExpensesService {
  private static readonly DEFAULT_CATEGORY_SPECS = [
    { name: 'Rent & Lease', accountCode: '6010', accountName: 'Rent Expense' },
    { name: 'Salaries & Wages', accountCode: '6020', accountName: 'Salaries & Wages' },
    { name: 'Electricity & Water (EWA)', accountCode: '6030', accountName: 'Electricity & Water (EWA)' },
    { name: 'Internet & Telecom', accountCode: '6040', accountName: 'Internet & Telecom (Batelco/Zain/stc)' },
    { name: 'Marketing & Advertising', accountCode: '6050', accountName: 'Marketing & Advertising' },
    { name: 'Office Supplies', accountCode: '6060', accountName: 'General Office Supplies' },
    { name: 'Other', accountCode: '6090', accountName: 'Other Expenses' },
  ] as const;

  private static inferAccountCode(categoryName: string): string {
    const lower = categoryName.toLowerCase();
    if (lower.includes('rent') || lower.includes('lease')) return '6010';
    if (lower.includes('salar') || lower.includes('wage') || lower.includes('payroll')) return '6020';
    if (lower.includes('electric') || lower.includes('water') || lower.includes('ewa') || lower.includes('util')) return '6030';
    if (lower.includes('internet') || lower.includes('telecom') || lower.includes('phone')) return '6040';
    if (lower.includes('market') || lower.includes('advert')) return '6050';
    if (lower.includes('suppl') || lower.includes('office')) return '6060';
    return '6090'; // Other Expenses
  }

  private static async ensureOtherAccountExists(
    companyId: string,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ) {
    let otherAcc = await tx.account.findUnique({
      where: { companyId_code: { companyId, code: '6090' } },
    });
    if (!otherAcc) {
      otherAcc = await tx.account.create({
        data: {
          companyId,
          code: '6090',
          name: 'Other Expenses',
          category: AccountCategory.EXPENSE,
          normalBalance: NormalBalance.DEBIT,
          isSystem: false,
        },
      });
    }
    return otherAcc;
  }

  /**
   * List expense categories for a company, auto-provisioning default categories and `6090 Other Expenses`.
   */
  static async listCategories(companyId: string) {
    await this.ensureOtherAccountExists(companyId);

    const existing = await rawPrisma.expenseCategory.findMany({
      where: { companyId },
      include: { defaultAccount: true },
    });

    const existingLower = new Set(existing.map((c) => c.name.trim().toLowerCase()));
    const missingSpecs = existing.length === 0
      ? this.DEFAULT_CATEGORY_SPECS
      : this.DEFAULT_CATEGORY_SPECS.filter((s) => s.name === 'Other' && !existingLower.has('other'));

    if (missingSpecs.length > 0) {
      const accounts = await rawPrisma.account.findMany({
        where: {
          companyId,
          code: { in: Array.from(new Set(missingSpecs.map((s) => s.accountCode))) },
        },
        select: { id: true, code: true },
      });
      const accByCode = new Map(accounts.map((a) => [a.code, a.id]));

      await rawPrisma.expenseCategory.createMany({
        data: missingSpecs.map((spec) => ({
          companyId,
          name: spec.name,
          defaultAccountId: accByCode.get(spec.accountCode),
        })),
        skipDuplicates: true,
      });
    }

    // Backfill any unlinked categories so every category has a dedicated GL ledger
    for (const cat of existing) {
      if (!cat.defaultAccountId) {
        const ledgerAcc = await this.ensureCategoryLedgerAccountInTx(rawPrisma, companyId, cat.name);
        await rawPrisma.expenseCategory.update({
          where: { id: cat.id },
          data: { defaultAccountId: ledgerAcc.id },
        });
      }
    }

    return rawPrisma.expenseCategory.findMany({
      where: { companyId },
      include: {
        defaultAccount: true,
        _count: {
          select: { expenses: true, recurringExpenses: true },
        },
      },
      orderBy: { name: 'asc' },
    });
  }

  private static async ensureCategoryLedgerAccountInTx(
    tx: Prisma.TransactionClient | typeof rawPrisma,
    companyId: string,
    categoryName: string
  ) {
    const trimmed = categoryName.trim();
    const matchedDefault = this.DEFAULT_CATEGORY_SPECS.find(
      (s) => s.name.toLowerCase() === trimmed.toLowerCase()
    );
    if (matchedDefault) {
      if (matchedDefault.accountCode === '6090') {
        return this.ensureOtherAccountExists(companyId, tx);
      }
      const stdAcc = await tx.account.findUnique({
        where: { companyId_code: { companyId, code: matchedDefault.accountCode } },
      });
      if (stdAcc) return stdAcc;
    }

    // Reuse an existing EXPENSE ledger if one already matches this category name
    const existingByName = await tx.account.findFirst({
      where: {
        companyId,
        category: AccountCategory.EXPENSE,
        name: { equals: trimmed, mode: 'insensitive' },
      },
    });
    if (existingByName) return existingByName;

    // Otherwise allocate the next available 6xxx operating expense ledger code (6100, 6110, ...)
    const existingExpenseAccounts = await tx.account.findMany({
      where: { companyId },
      select: { code: true },
    });
    const usedCodes = new Set(existingExpenseAccounts.map((a) => a.code));
    let nextNum = 6100;
    while (usedCodes.has(String(nextNum)) && nextNum < 6999) {
      nextNum += 10;
    }
    if (usedCodes.has(String(nextNum))) {
      nextNum = 6100;
      while (usedCodes.has(String(nextNum)) && nextNum < 6999) {
        nextNum += 1;
      }
    }

    const indirectGroup = await tx.accountGroup.findFirst({
      where: {
        companyId,
        rootType: 'EXPENSE',
        OR: [{ code: '6000G' }, { name: { contains: 'Indirect', mode: 'insensitive' } }],
      },
      select: { id: true },
    });

    return tx.account.create({
      data: {
        companyId,
        code: String(nextNum),
        name: trimmed,
        category: AccountCategory.EXPENSE,
        normalBalance: NormalBalance.DEBIT,
        groupId: indirectGroup?.id ?? null,
        isSystem: false,
      },
    });
  }

  /**
   * Create an expense category with its own dedicated Expense GL account (built-in defaults map to 6010..6090).
   */
  static async createCategory(companyId: string, input: CreateExpenseCategoryInput) {
    const existing = await rawPrisma.expenseCategory.findFirst({
      where: { companyId, name: { equals: input.name.trim(), mode: 'insensitive' } },
    });

    if (existing) {
      throw new BadRequestError(`Expense category '${input.name}' already exists.`);
    }

    return rawPrisma.$transaction(async (tx) => {
      let resolvedDefaultAccountId = input.defaultAccountId;
      if (resolvedDefaultAccountId) {
        await assertTenantOwned(
          tx.account.findFirst({ where: { id: resolvedDefaultAccountId, companyId } }),
          'Default Account',
          resolvedDefaultAccountId
        );
      } else {
        const ledgerAcc = await this.ensureCategoryLedgerAccountInTx(tx, companyId, input.name);
        resolvedDefaultAccountId = ledgerAcc.id;
      }

      return tx.expenseCategory.create({
        data: {
          ...(input.id ? { id: input.id } : {}),
          companyId,
          name: input.name.trim(),
          defaultAccountId: resolvedDefaultAccountId,
        },
        include: {
          defaultAccount: true,
        },
      });
    });
  }

  private static creditCodeForMethod(method: string, hasSupplier = false): string {
    if (method === 'CREDIT') return hasSupplier ? '2010' : '2020';
    return resolveCreditAccountForSource(method as any, { creditAccount: hasSupplier ? '2010' : '2020' });
  }

  /**
   * Create an operational direct expense and post balanced double-entry ledger lines.
   */
  static async createExpense(companyId: string, userId: string, input: CreateExpenseInput) {
    const category = await rawPrisma.expenseCategory.findFirst({
      where: { id: input.categoryId, companyId },
      include: { defaultAccount: true },
    });

    if (!category) {
      throw new NotFoundError('Expense Category', input.categoryId);
    }

    if (input.supplierId) {
      await assertTenantOwned(
        rawPrisma.supplier.findFirst({ where: { id: input.supplierId, companyId } }),
        'Supplier',
        input.supplierId
      );
    }
    if (input.partyId) {
      await assertTenantOwned(
        rawPrisma.party.findFirst({ where: { id: input.partyId, companyId } }),
        'Party',
        input.partyId
      );
    }

    const isCredit = input.paymentMethod === 'CREDIT' || input.status === 'PENDING';
    const effectiveFunding = isCredit
      ? DisbursementSource.CREDIT
      : normalizeDisbursementSource(input.paymentMethod);

    const expenseDate = input.expenseDate ? new Date(input.expenseDate) : new Date();
    const dueDate = isCredit && input.dueDate ? new Date(input.dueDate) : null;
    const amountDec = BHDDecimal.roundBHD(new Decimal(input.amount));
    const taxDec = BHDDecimal.roundBHD(new Decimal(input.taxAmount ?? 0));
    const totalDec = amountDec.add(taxDec);

    return rawPrisma.$transaction(async (tx) => {
      const hasSupplier = Boolean(input.supplierId);
      const partyCtx = isCredit && input.supplierId
        ? await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, input.supplierId)
        : null;

      let creditAccountCode = this.creditCodeForMethod(input.paymentMethod, hasSupplier);
      if (isCredit && !hasSupplier) {
        creditAccountCode = '2020';
        await ensureSystemControlAccountInTx(tx, companyId, '2020');
      }

      const fundingCheck = isCredit
        ? {
            creditAccountCode,
            isReimbursable: false,
            resolvedUserId: null as string | null,
            resolvedPartyId: null as string | null,
            resolvedLabel: null as string | null,
          }
        : await validateAndEnsureFundingInTx(
            tx,
            companyId,
            effectiveFunding,
            input.fundedByUserId,
            input.fundedByLabel,
            input.fundedByPartyId
          );
      if (!isCredit && input.paymentMethod === 'PETTY_CASH') {
        creditAccountCode = '1030';
      } else if (!isCredit) {
        creditAccountCode = fundingCheck.creditAccountCode;
      }

      let debitAccountCode = category.defaultAccount?.code;
      if (!debitAccountCode) {
        const inferred = this.inferAccountCode(category.name);
        if (inferred === '6090') {
          await this.ensureOtherAccountExists(companyId, tx);
        }
        debitAccountCode = inferred;
      }

      const lines = [
        {
          accountCode: debitAccountCode,
          debit: amountDec,
          credit: new Decimal(0),
          description: `Expense: ${category.name} - ${input.description}`,
        },
      ];

      if (taxDec.gt(0)) {
        lines.push({
          accountCode: '2110', // VAT Input Tax (Recoverable)
          debit: taxDec,
          credit: new Decimal(0),
          description: `VAT 10% on ${category.name}`,
        });
      }

      lines.push({
        accountCode: creditAccountCode,
        debit: new Decimal(0),
        credit: totalDec,
        description: isCredit
          ? `Accrued/Payable (Pending) for ${category.name} - ${input.description}`
          : fundingCheck.isReimbursable
            ? `Paid by ${fundingCheck.resolvedLabel ?? 'Staff/Shareholder'} for ${category.name}`
            : `Disbursement via ${input.paymentMethod} for ${category.name}`,
        ...(partyCtx ? { partyId: partyCtx.partyId, partyLedgerId: partyCtx.partyLedgerId } : {}),
      });

      const journalEntry = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Expense: ${category.name} - ${input.description}`,
          referenceType: 'EXPENSE',
          transactionDate: expenseDate,
          lines,
        },
        tx
      );

      const expense = await tx.expense.create({
        data: {
          ...(input.id ? { id: input.id } : {}),
          companyId,
          categoryId: category.id,
          supplierId: input.supplierId ?? null,
          partyId: partyCtx?.partyId ?? input.partyId ?? null,
          payeeName: input.payeeName?.trim() || null,
          journalEntryId: journalEntry.id,
          amount: amountDec.toNumber(),
          taxAmount: taxDec.toNumber(),
          total: totalDec.toNumber(),
          paidAmount: isCredit ? 0 : totalDec.toNumber(),
          balanceDue: isCredit ? totalDec.toNumber() : 0,
          status: isCredit ? 'PENDING' : 'PAID',
          paymentMethod: isCredit ? 'CREDIT' : input.paymentMethod,
          fundingSource: effectiveFunding,
          fundedByUserId: fundingCheck.resolvedUserId,
          fundedByPartyId: fundingCheck.resolvedPartyId,
          fundedByLabel: fundingCheck.resolvedLabel,
          reimbursementStatus: fundingCheck.isReimbursable ? 'PENDING' : null,
          reimbursedAmount: 0,
          expenseDate,
          dueDate,
          description: input.description,
          receiptUrl: input.receiptUrl,
          receiptFileName: input.receiptFileName ?? undefined,
          receiptFileData: input.receiptFileData ?? undefined,
        },
        select: {
          id: true,
          companyId: true,
          categoryId: true,
          supplierId: true,
          partyId: true,
          payeeName: true,
          journalEntryId: true,
          amount: true,
          taxAmount: true,
          total: true,
          paidAmount: true,
          balanceDue: true,
          status: true,
          paymentMethod: true,
          fundingSource: true,
          fundedByUserId: true,
          fundedByPartyId: true,
          fundedByLabel: true,
          reimbursementStatus: true,
          reimbursedAmount: true,
          expenseDate: true,
          dueDate: true,
          description: true,
          receiptUrl: true,
          receiptFileName: true,
          createdAt: true,
          category: { include: { defaultAccount: true } },
          supplier: true,
          journalEntry: { select: { id: true, entryNumber: true, status: true } },
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'EXPENSE_RECORDED',
          entityType: 'Expense',
          entityId: expense.id,
          newState: {
            categoryName: category.name,
            total: expense.total,
            paymentMethod: expense.paymentMethod,
            journalEntryNumber: journalEntry.entryNumber,
          },
        },
      });

      return {
        ...expense,
        hasReceipt: Boolean(expense.receiptFileName || expense.receiptUrl),
      };
    });
  }

  /**
   * Edit an existing expense and synchronize its linked JournalEntry cleanly.
   */
  static async editExpense(
    companyId: string,
    userId: string,
    expenseId: string,
    input: UpdateExpenseInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await tx.expense.findFirst({
        where: { id: expenseId, companyId },
        include: {
          category: { include: { defaultAccount: true } },
          journalEntry: { include: { lines: { include: { account: true } } } },
          _count: { select: { paymentAllocations: true } },
        },
      });
      if (!existing) {
        throw new NotFoundError('Expense', expenseId);
      }

      const paidDec = new Decimal(existing.paidAmount?.toString() ?? '0');
      const hasPayments =
        existing.paymentMethod === 'CREDIT' && (paidDec.gt(0) || existing._count.paymentAllocations > 0);
      if (
        hasPayments &&
        (input.amount !== undefined ||
          input.taxAmount !== undefined ||
          input.paymentMethod !== undefined ||
          input.supplierId !== undefined)
      ) {
        throw new BadRequestError(
          'Cannot modify amount, supplier, or payment method of an expense with recorded payments. Void the payment voucher first.'
        );
      }

      let category = existing.category;
      if (input.categoryId && input.categoryId !== existing.categoryId) {
        const nextCat = await tx.expenseCategory.findFirst({
          where: { id: input.categoryId, companyId },
          include: { defaultAccount: true },
        });
        if (!nextCat) throw new NotFoundError('Expense Category', input.categoryId);
        category = nextCat;
      }

      const amountDec = BHDDecimal.roundBHD(
        new Decimal(input.amount ?? existing.amount.toString())
      );
      const taxDec = BHDDecimal.roundBHD(
        new Decimal(input.taxAmount ?? existing.taxAmount.toString())
      );
      const totalDec = amountDec.add(taxDec);
      const paymentMethod = input.paymentMethod ?? existing.paymentMethod;
      const isCredit = paymentMethod === 'CREDIT';
      const supplierId =
        input.supplierId !== undefined ? input.supplierId : existing.supplierId;
      if (supplierId && supplierId !== existing.supplierId) {
        await assertTenantOwned(
          tx.supplier.findFirst({ where: { id: supplierId, companyId } }),
          'Supplier',
          supplierId
        );
      }
      const partyCtx = isCredit && supplierId
        ? await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, supplierId)
        : null;
      const description = input.description ?? existing.description;
      const creditAccountCode = this.creditCodeForMethod(paymentMethod, Boolean(supplierId));
      if (['2020', '2030', '2040', '3010'].includes(creditAccountCode)) {
        await ensureSystemControlAccountInTx(tx, companyId, creditAccountCode);
      }
      const debitAccountCode =
        category.defaultAccount?.code ?? this.inferAccountCode(category.name);
      if (debitAccountCode === '6090') {
        await this.ensureOtherAccountExists(companyId, tx);
      }

      if (existing.journalEntry && existing.journalEntry.status === 'POSTED') {
        const lines = [
          {
            accountCode: debitAccountCode,
            debit: amountDec,
            credit: new Decimal(0),
            description: `Expense: ${category.name} - ${description}`,
          },
          ...(taxDec.gt(0)
            ? [
                {
                  accountCode: '2110',
                  debit: taxDec,
                  credit: new Decimal(0),
                  description: `VAT 10% on ${category.name}`,
                },
              ]
            : []),
          {
            accountCode: creditAccountCode,
            debit: new Decimal(0),
            credit: totalDec,
            description: isCredit
              ? `Payable (Unpaid) for ${category.name} - ${description}`
              : `Disbursement via ${paymentMethod} for ${category.name}`,
            ...(partyCtx ? { partyId: partyCtx.partyId, partyLedgerId: partyCtx.partyLedgerId } : {}),
          },
        ];

        const codes = Array.from(new Set(lines.map((l) => l.accountCode)));
        const accs = await tx.account.findMany({
          where: { companyId, code: { in: codes } },
        });
        const accMap = new Map(accs.map((a) => [a.code, a.id]));

        await tx.journalEditAudit.create({
          data: {
            journalEntryId: existing.journalEntry.id,
            editedById: userId,
            reasonNote: input.reasonNote || 'Expense record edited',
            previousSnapshot: {
              description: existing.journalEntry.description,
              lines: existing.journalEntry.lines.map((l) => ({
                accountCode: l.account.code,
                debit: l.debit.toString(),
                credit: l.credit.toString(),
              })),
            },
            newSnapshot: {
              description: `Expense: ${category.name} - ${description}`,
              lines: lines.map((l) => ({
                accountCode: l.accountCode,
                debit: l.debit.toString(),
                credit: l.credit.toString(),
              })),
            },
          },
        });

        await tx.journalLine.deleteMany({ where: { journalEntryId: existing.journalEntry.id } });
        await tx.journalEntry.update({
          where: { id: existing.journalEntry.id },
          data: {
            description: `Expense: ${category.name} - ${description}`,
            lines: {
              create: lines.map((l) => ({
                accountId: accMap.get(l.accountCode)!,
                debit: l.debit.toNumber(),
                credit: l.credit.toNumber(),
                description: l.description,
                ...('partyId' in l && l.partyId
                  ? { partyId: l.partyId, partyLedgerId: l.partyLedgerId }
                  : {}),
              })),
            },
          },
        });
      }

      const updated = await tx.expense.update({
        where: { id: existing.id },
        data: {
          categoryId: category.id,
          supplierId: supplierId ?? null,
          description,
          amount: amountDec.toNumber(),
          taxAmount: taxDec.toNumber(),
          total: totalDec.toNumber(),
          paidAmount: isCredit ? 0 : totalDec.toNumber(),
          balanceDue: isCredit ? totalDec.toNumber() : 0,
          status: isCredit ? 'PENDING' : 'PAID',
          paymentMethod,
          ...(input.payeeName !== undefined ? { payeeName: input.payeeName?.trim() || null } : {}),
          ...(input.dueDate !== undefined
            ? { dueDate: input.dueDate ? new Date(input.dueDate) : null }
            : {}),
          ...(input.receiptFileName !== undefined ? { receiptFileName: input.receiptFileName } : {}),
          ...(input.receiptFileData !== undefined ? { receiptFileData: input.receiptFileData } : {}),
        },
        select: {
          id: true,
          companyId: true,
          categoryId: true,
          supplierId: true,
          partyId: true,
          payeeName: true,
          journalEntryId: true,
          amount: true,
          taxAmount: true,
          total: true,
          paidAmount: true,
          balanceDue: true,
          status: true,
          paymentMethod: true,
          fundingSource: true,
          fundedByUserId: true,
          fundedByPartyId: true,
          fundedByLabel: true,
          reimbursementStatus: true,
          reimbursedAmount: true,
          expenseDate: true,
          dueDate: true,
          description: true,
          receiptUrl: true,
          receiptFileName: true,
          createdAt: true,
          category: { include: { defaultAccount: true } },
          supplier: true,
          journalEntry: { select: { id: true, entryNumber: true, status: true } },
        },
      });

      return { ...updated, hasReceipt: Boolean(updated.receiptFileName || updated.receiptUrl) };
    });
  }

  /**
   * Delete an expense and post an IFRS-safe compensating REVERSAL JournalEntry inside one transaction.
   */
  static async deleteExpense(companyId: string, userId: string, expenseId: string) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await tx.expense.findFirst({
        where: { id: expenseId, companyId },
        include: {
          journalEntry: { include: { lines: { include: { account: true } } } },
          _count: { select: { paymentAllocations: true, expensePayments: { where: { isReversed: false } } } },
        },
      });
      if (!existing) throw new NotFoundError('Expense', expenseId);
      if (
        (existing.paymentMethod === 'CREDIT' &&
          (new Decimal(existing.paidAmount?.toString() ?? '0').gt(0) ||
            existing._count.paymentAllocations > 0 ||
            existing._count.expensePayments > 0)) ||
        new Decimal(existing.reimbursedAmount?.toString() ?? '0').gt(0)
      ) {
        throw new BadRequestError(
          'Cannot delete an expense with recorded payments or reimbursements. Revert them first.'
        );
      }

      let reversalEntryNumber: string | null = null;
      if (
        existing.journalEntry &&
        existing.journalEntry.status === 'POSTED' &&
        !existing.journalEntry.reversalPairId
      ) {
        const reversalEntry = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `REVERSAL of ${existing.journalEntry.entryNumber} (Deleted Expense)`,
            referenceType: 'REVERSAL',
            referenceId: existing.journalEntry.id,
            lines: existing.journalEntry.lines.map((line) => ({
              accountCode: line.account.code,
              debit: new Decimal(line.credit.toString()),
              credit: new Decimal(line.debit.toString()),
              description: `Reversal of deleted expense (${existing.description})`,
            })),
          },
          tx
        );
        reversalEntryNumber = reversalEntry.entryNumber;
        await tx.journalEntry.update({
          where: { id: existing.journalEntry.id },
          data: { status: 'REVERSED', reversedById: userId, reversalPairId: reversalEntry.id },
        });
        await tx.journalEntry.update({
          where: { id: reversalEntry.id },
          data: { reversalPairId: existing.journalEntry.id },
        });
      }

      await tx.expense.delete({ where: { id: existing.id } });
      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'EXPENSE_DELETED',
          entityType: 'Expense',
          entityId: existing.id,
          previousState: { description: existing.description, total: Number(existing.total) },
          newState: { reversalEntryNumber },
        },
      });

      return { deletedId: existing.id, reversalEntryNumber };
    });
  }

  static async getExpenseReceipt(companyId: string, expenseId: string) {
    const expense = await rawPrisma.expense.findFirst({
      where: { id: expenseId, companyId },
      select: {
        id: true,
        receiptFileName: true,
        receiptFileData: true,
        receiptUrl: true,
      },
    });
    if (!expense) throw new NotFoundError('Expense', expenseId);
    return expense;
  }

  /**
   * List direct expenses (omitting heavy base64 attachment payloads for fast table loading).
   */
  static async listExpenses(
    companyId: string,
    filters?: {
      categoryId?: string;
      supplierId?: string;
      status?: string;
      startDate?: Date;
      endDate?: Date;
      limit?: number;
      offset?: number;
    }
  ) {
    const where: Prisma.ExpenseWhereInput = {
      companyId,
      ...(filters?.categoryId ? { categoryId: filters.categoryId } : {}),
      ...(filters?.supplierId ? { supplierId: filters.supplierId } : {}),
      ...(filters?.status ? { status: filters.status } : {}),
      ...(filters?.startDate || filters?.endDate
        ? {
            expenseDate: {
              ...(filters?.startDate ? { gte: filters.startDate } : {}),
              ...(filters?.endDate ? { lte: filters.endDate } : {}),
            },
          }
        : {}),
    };

    const limit = filters?.limit ?? 50;
    const offset = filters?.offset ?? 0;

    const [expenses, total] = await Promise.all([
      rawPrisma.expense.findMany({
        where,
        select: {
          id: true,
          companyId: true,
          categoryId: true,
          supplierId: true,
          partyId: true,
          payeeName: true,
          journalEntryId: true,
          amount: true,
          taxAmount: true,
          total: true,
          paidAmount: true,
          balanceDue: true,
          status: true,
          paymentMethod: true,
          fundingSource: true,
          fundedByUserId: true,
          fundedByPartyId: true,
          fundedByLabel: true,
          reimbursementStatus: true,
          reimbursedAmount: true,
          expenseDate: true,
          dueDate: true,
          description: true,
          receiptUrl: true,
          receiptFileName: true,
          createdAt: true,
          category: { include: { defaultAccount: true } },
          supplier: true,
          journalEntry: { select: { id: true, entryNumber: true, status: true } },
        },
        orderBy: { expenseDate: 'desc' },
        take: limit,
        skip: offset,
      }),
      rawPrisma.expense.count({ where }),
    ]);

    return {
      total,
      limit,
      offset,
      expenses: expenses.map((e) => ({
        ...e,
        hasReceipt: Boolean(e.receiptFileName || e.receiptUrl),
      })),
    };
  }

  /**
   * List recurring expenses for a company.
   */
  static async listRecurringExpenses(companyId: string, status?: 'ACTIVE' | 'PAUSED' | 'CANCELLED') {
    return rawPrisma.recurringExpense.findMany({
      where: {
        companyId,
        ...(status ? { status } : {}),
      },
      include: {
        category: true,
      },
      orderBy: { nextExpenseDate: 'asc' },
    });
  }

  /**
   * Create a recurring expense schedule.
   */
  static async createRecurringExpense(
    companyId: string,
    input: CreateRecurringExpenseInput,
    overrideId?: string
  ) {
    const category = await rawPrisma.expenseCategory.findFirst({
      where: { id: input.categoryId, companyId },
    });

    if (!category) {
      throw new NotFoundError('Expense Category', input.categoryId);
    }

    const nextDate = new Date(input.nextExpenseDate);
    const amountDec = BHDDecimal.roundBHD(new Decimal(input.amount));

    return rawPrisma.recurringExpense.create({
      data: {
        ...(overrideId ? { id: overrideId } : {}),
        companyId,
        title: input.title,
        categoryId: category.id,
        description: input.description,
        amount: amountDec.toNumber(),
        taxRate: input.taxRate ?? 0.10,
        paymentSource: input.paymentSource,
        frequency: input.frequency,
        nextExpenseDate: nextDate,
        status: 'ACTIVE',
        defaultStatus: input.defaultStatus ?? 'PAID',
        dueDaysOffset: input.dueDaysOffset ?? 0,
      },
      include: {
        category: true,
      },
    });
  }

  /**
   * Record a partial or full settlement against a PENDING / PARTIALLY_PAID expense (`2020` or `2010`).
   */
  static async recordExpensePayment(
    companyId: string,
    userId: string,
    expenseId: string,
    input: RecordExpensePaymentInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const expense = await assertTenantOwned(
        tx.expense.findFirst({
          where: { id: expenseId, companyId },
          include: { category: true, supplier: true },
        }),
        'Expense',
        expenseId
      );

      if (expense.status === 'CANCELLED') {
        throw new BadRequestError('Cannot record payment against a cancelled expense.');
      }

      const totalDec = BHDDecimal.roundBHD(new Decimal(expense.total.toString()));
      const paidDec = BHDDecimal.roundBHD(new Decimal(expense.paidAmount.toString()));
      const remaining = BHDDecimal.roundBHD(totalDec.sub(paidDec));
      const payDec = BHDDecimal.roundBHD(new Decimal(input.amount));

      if (remaining.lte(0)) {
        throw new BadRequestError('This expense is already fully paid.');
      }
      if (payDec.gt(remaining)) {
        throw new BadRequestError(
          `Payment (${payDec.toFixed(3)} BHD) exceeds remaining expense balance (${remaining.toFixed(3)} BHD).`
        );
      }

      const normalizedSource = normalizeDisbursementSource(input.paymentSource);
      const fundingCheck = await validateAndEnsureFundingInTx(
        tx,
        companyId,
        normalizedSource,
        input.fundedByUserId,
        input.fundedByLabel,
        input.fundedByPartyId
      );

      const liabilityAccountCode = expense.supplierId ? '2010' : '2020';
      await ensureSystemControlAccountInTx(tx, companyId, liabilityAccountCode);
      const partyCtx = expense.supplierId
        ? await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, expense.supplierId)
        : null;

      const payDate = input.paymentDate ? new Date(input.paymentDate) : new Date();
      const je = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Settle Expense (${expense.category.name}): ${expense.description}`,
          referenceType: 'EXPENSE_SETTLEMENT',
          referenceId: expense.id,
          transactionDate: payDate,
          lines: [
            {
              accountCode: liabilityAccountCode,
              debit: payDec,
              credit: new Decimal(0),
              description: `Discharge payable for ${expense.category.name}`,
              ...(partyCtx ? { partyId: partyCtx.partyId, partyLedgerId: partyCtx.partyLedgerId } : {}),
            },
            {
              accountCode: fundingCheck.creditAccountCode,
              debit: new Decimal(0),
              credit: payDec,
              description: fundingCheck.isReimbursable
                ? `Paid by ${fundingCheck.resolvedLabel ?? 'Staff/Shareholder'}`
                : `Disbursement via ${input.paymentSource}`,
            },
          ],
        },
        tx
      );

      const expPayment = await tx.expensePayment.create({
        data: {
          companyId,
          expenseId: expense.id,
          amount: payDec.toNumber(),
          paymentDate: payDate,
          paymentSource: normalizedSource,
          fundedByUserId: fundingCheck.resolvedUserId,
          fundedByPartyId: fundingCheck.resolvedPartyId,
          fundedByLabel: fundingCheck.resolvedLabel,
          reimbursementStatus: fundingCheck.isReimbursable ? 'PENDING' : null,
          reimbursedAmount: 0,
          reference: input.reference?.trim() || null,
          notes: input.notes?.trim() || null,
          journalEntryId: je.id,
        },
      });

      const newPaid = BHDDecimal.roundBHD(paidDec.add(payDec));
      const newBalance = BHDDecimal.roundBHD(Decimal.max(0, totalDec.sub(newPaid)));
      const newStatus = newBalance.lte(0) ? 'PAID' : 'PARTIALLY_PAID';

      const updatedExpense = await tx.expense.update({
        where: { id: expense.id },
        data: {
          paidAmount: newPaid.toNumber(),
          balanceDue: newBalance.toNumber(),
          status: newStatus,
        },
        include: { category: { include: { defaultAccount: true } }, supplier: true },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'EXPENSE_SETTLED',
          entityType: 'Expense',
          entityId: expense.id,
          newState: {
            paymentId: expPayment.id,
            amount: payDec.toNumber(),
            paymentSource: normalizedSource,
            status: newStatus,
          },
        },
      });

      return { expense: updatedExpense, payment: expPayment };
    });
  }

  /**
   * Reverts all active settlements on an expense back to PENDING (`2020` or `2010`),
   * blocked if any third-party reimbursement has already been settled.
   */
  static async revertExpensePayment(
    companyId: string,
    userId: string,
    expenseId: string,
    reason?: string
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const expense = await assertTenantOwned(
        tx.expense.findFirst({
          where: { id: expenseId, companyId },
          include: {
            category: true,
            expensePayments: { where: { isReversed: false } },
            paymentAllocations: { where: { amount: { gt: 0 } } },
          },
        }),
        'Expense',
        expenseId
      );

      if (expense.expensePayments.length === 0 && expense.paymentAllocations.length === 0) {
        throw new BadRequestError('This expense has no settlements to revert.');
      }

      const hasSettledReimbursement = expense.expensePayments.some(
        (p) =>
          p.reimbursementStatus === 'PAID' ||
          p.reimbursementStatus === 'PARTIALLY_PAID' ||
          new Decimal(p.reimbursedAmount.toString()).gt(0)
      );
      if (hasSettledReimbursement) {
        throw new BadRequestError(
          'Cannot revert expense payment because an employee/shareholder reimbursement has already been settled.'
        );
      }

      const liabilityAccountCode = expense.supplierId ? '2010' : '2020';
      await ensureSystemControlAccountInTx(tx, companyId, liabilityAccountCode);
      const partyCtx = expense.supplierId
        ? await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, expense.supplierId)
        : null;

      for (const p of expense.expensePayments) {
        const amtDec = BHDDecimal.roundBHD(new Decimal(p.amount.toString()));
        const restoreCode = resolveCreditAccountForSource(p.paymentSource, { creditAccount: '1020' });
        await ensureSystemControlAccountInTx(tx, companyId, restoreCode);
        await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `Revert Expense Payment (${expense.category.name})${reason ? `: ${reason}` : ''}`,
            referenceType: 'REVERSAL',
            referenceId: p.journalEntryId ?? expense.id,
            lines: [
              {
                accountCode: restoreCode,
                debit: amtDec,
                credit: new Decimal(0),
                description: `Restore ${p.paymentSource} from reverted expense payment`,
              },
              {
                accountCode: liabilityAccountCode,
                debit: new Decimal(0),
                credit: amtDec,
                description: `Restore unpaid balance for ${expense.description}`,
                ...(partyCtx ? { partyId: partyCtx.partyId, partyLedgerId: partyCtx.partyLedgerId } : {}),
              },
            ],
          },
          tx
        );
        await tx.expensePayment.update({
          where: { id: p.id },
          data: { isReversed: true },
        });
      }

      const totalDec = BHDDecimal.roundBHD(new Decimal(expense.total.toString()));
      const updated = await tx.expense.update({
        where: { id: expense.id },
        data: {
          paidAmount: 0,
          balanceDue: totalDec.toNumber(),
          status: 'PENDING',
        },
        include: { category: { include: { defaultAccount: true } }, supplier: true },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'EXPENSE_PAYMENT_REVERTED',
          entityType: 'Expense',
          entityId: expense.id,
          newState: { status: 'PENDING', balanceDue: totalDec.toNumber(), reason: reason || null },
        },
      });

      return updated;
    });
  }

  /**
   * Lists open and settled Employee (`2030`) and Shareholder (`2040`) reimbursement obligations.
   */
  static async listReimbursements(
    companyId: string,
    filters?: { liabilityAccountCode?: string; status?: string; userId?: string }
  ) {
    const [expenses, bills, expPayments, settlements] = await Promise.all([
      rawPrisma.expense.findMany({
        where: {
          companyId,
          fundingSource: { in: [DisbursementSource.EMPLOYEE_REIMBURSABLE, DisbursementSource.SHAREHOLDER_LOAN] },
          ...(filters?.userId ? { fundedByUserId: filters.userId } : {}),
        },
        include: { category: true, fundedByUser: { select: { id: true, fullName: true } } },
        orderBy: { expenseDate: 'desc' },
      }),
      rawPrisma.purchaseBill.findMany({
        where: {
          companyId,
          fundingSource: { in: [DisbursementSource.EMPLOYEE_REIMBURSABLE, DisbursementSource.SHAREHOLDER_LOAN] },
          ...(filters?.userId ? { fundedByUserId: filters.userId } : {}),
        },
        include: { supplier: true, fundedByUser: { select: { id: true, fullName: true } } },
        orderBy: { billDate: 'desc' },
      }),
      rawPrisma.expensePayment.findMany({
        where: {
          companyId,
          isReversed: false,
          paymentSource: { in: [DisbursementSource.EMPLOYEE_REIMBURSABLE, DisbursementSource.SHAREHOLDER_LOAN] },
          ...(filters?.userId ? { fundedByUserId: filters.userId } : {}),
        },
        include: {
          expense: { include: { category: true } },
          fundedByUser: { select: { id: true, fullName: true } },
        },
        orderBy: { paymentDate: 'desc' },
      }),
      rawPrisma.reimbursementSettlement.findMany({
        where: { companyId },
        orderBy: { createdAt: 'desc' },
        take: 100,
      }),
    ]);

    const obligations: any[] = [];
    for (const e of expenses) {
      const code = e.fundingSource === DisbursementSource.EMPLOYEE_REIMBURSABLE ? '2030' : '2040';
      if (filters?.liabilityAccountCode && code !== filters.liabilityAccountCode) continue;
      const st = e.reimbursementStatus ?? 'PENDING';
      if (filters?.status && st !== filters.status) continue;
      const tot = BHDDecimal.roundBHD(new Decimal(e.total.toString()));
      const reimb = BHDDecimal.roundBHD(new Decimal(e.reimbursedAmount.toString()));
      obligations.push({
        sourceType: 'EXPENSE',
        sourceId: e.id,
        liabilityAccountCode: code,
        fundingSource: e.fundingSource,
        beneficiaryUserId: e.fundedByUserId,
        beneficiaryName: e.fundedByLabel ?? e.fundedByUser?.fullName ?? 'Staff/Shareholder',
        description: `${e.category.name}: ${e.description}`,
        date: e.expenseDate,
        totalAmount: tot.toNumber(),
        reimbursedAmount: reimb.toNumber(),
        remainingAmount: BHDDecimal.roundBHD(Decimal.max(0, tot.sub(reimb))).toNumber(),
        reimbursementStatus: st,
      });
    }
    for (const b of bills) {
      const code = b.fundingSource === DisbursementSource.EMPLOYEE_REIMBURSABLE ? '2030' : '2040';
      if (filters?.liabilityAccountCode && code !== filters.liabilityAccountCode) continue;
      const st = b.reimbursementStatus ?? 'PENDING';
      if (filters?.status && st !== filters.status) continue;
      const tot = BHDDecimal.roundBHD(new Decimal(b.paidAmount.toString()).gt(0) ? new Decimal(b.paidAmount.toString()) : new Decimal(b.totalAmount.toString()));
      const reimb = BHDDecimal.roundBHD(new Decimal(b.reimbursedAmount.toString()));
      obligations.push({
        sourceType: 'PURCHASE_BILL',
        sourceId: b.id,
        liabilityAccountCode: code,
        fundingSource: b.fundingSource,
        beneficiaryUserId: b.fundedByUserId,
        beneficiaryName: b.fundedByLabel ?? b.fundedByUser?.fullName ?? 'Staff/Shareholder',
        description: `Bill ${b.billNumber} (${b.supplier.name})`,
        date: b.billDate,
        totalAmount: tot.toNumber(),
        reimbursedAmount: reimb.toNumber(),
        remainingAmount: BHDDecimal.roundBHD(Decimal.max(0, tot.sub(reimb))).toNumber(),
        reimbursementStatus: st,
      });
    }
    for (const ep of expPayments) {
      const code = ep.paymentSource === DisbursementSource.EMPLOYEE_REIMBURSABLE ? '2030' : '2040';
      if (filters?.liabilityAccountCode && code !== filters.liabilityAccountCode) continue;
      const st = ep.reimbursementStatus ?? 'PENDING';
      if (filters?.status && st !== filters.status) continue;
      const tot = BHDDecimal.roundBHD(new Decimal(ep.amount.toString()));
      const reimb = BHDDecimal.roundBHD(new Decimal(ep.reimbursedAmount.toString()));
      obligations.push({
        sourceType: 'EXPENSE_PAYMENT',
        sourceId: ep.id,
        liabilityAccountCode: code,
        fundingSource: ep.paymentSource,
        beneficiaryUserId: ep.fundedByUserId,
        beneficiaryName: ep.fundedByLabel ?? ep.fundedByUser?.fullName ?? 'Staff/Shareholder',
        description: `Settlement: ${ep.expense.category.name} - ${ep.expense.description}`,
        date: ep.paymentDate,
        totalAmount: tot.toNumber(),
        reimbursedAmount: reimb.toNumber(),
        remainingAmount: BHDDecimal.roundBHD(Decimal.max(0, tot.sub(reimb))).toNumber(),
        reimbursementStatus: st,
      });
    }

    return { obligations, settlements };
  }

  /**
   * Atomically reimburses one or more open Employee (`2030`) or Shareholder (`2040`) obligations from Cash (`1010`) or Bank (`1020`).
   */
  static async settleReimbursements(
    companyId: string,
    userId: string,
    input: SettleReimbursementInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const expectedFunding =
        input.liabilityAccountCode === '2030'
          ? DisbursementSource.EMPLOYEE_REIMBURSABLE
          : DisbursementSource.SHAREHOLDER_LOAN;
      const creditCode = input.disbursementSource === 'CASH' ? '1010' : '1020';
      await ensureSystemControlAccountInTx(tx, companyId, input.liabilityAccountCode);

      let totalPayDec = new Decimal(0);
      const settledRecords: any[] = [];

      for (const item of input.items) {
        if (item.sourceType === 'EXPENSE') {
          const exp = await assertTenantOwned(
            tx.expense.findFirst({ where: { id: item.sourceId, companyId } }),
            'Expense',
            item.sourceId
          );
          if (exp.fundingSource !== expectedFunding) {
            throw new BadRequestError('Expense funding source does not match selected reimbursement liability account.');
          }
          const tot = BHDDecimal.roundBHD(new Decimal(exp.total.toString()));
          const prev = BHDDecimal.roundBHD(new Decimal(exp.reimbursedAmount.toString()));
          const remaining = BHDDecimal.roundBHD(tot.sub(prev));
          const pay = item.amount !== undefined ? BHDDecimal.roundBHD(new Decimal(item.amount)) : remaining;
          if (pay.lte(0) || pay.gt(remaining)) {
            throw new BadRequestError(`Invalid reimbursement amount for expense (${remaining.toFixed(3)} BHD remaining).`);
          }
          const nextReimb = BHDDecimal.roundBHD(prev.add(pay));
          const nextStatus = nextReimb.gte(tot) ? 'PAID' : 'PARTIALLY_PAID';
          await tx.expense.update({
            where: { id: exp.id },
            data: { reimbursedAmount: nextReimb.toNumber(), reimbursementStatus: nextStatus },
          });
          totalPayDec = totalPayDec.add(pay);
          settledRecords.push({ ...item, pay, beneficiaryUserId: exp.fundedByUserId, beneficiaryPartyId: exp.fundedByPartyId, beneficiaryLabel: exp.fundedByLabel });
        } else if (item.sourceType === 'PURCHASE_BILL') {
          const bill = await assertTenantOwned(
            tx.purchaseBill.findFirst({ where: { id: item.sourceId, companyId } }),
            'PurchaseBill',
            item.sourceId
          );
          if (bill.fundingSource !== expectedFunding) {
            throw new BadRequestError('Purchase Bill funding source does not match selected reimbursement liability account.');
          }
          const tot = BHDDecimal.roundBHD(new Decimal(bill.paidAmount.toString()).gt(0) ? new Decimal(bill.paidAmount.toString()) : new Decimal(bill.totalAmount.toString()));
          const prev = BHDDecimal.roundBHD(new Decimal(bill.reimbursedAmount.toString()));
          const remaining = BHDDecimal.roundBHD(tot.sub(prev));
          const pay = item.amount !== undefined ? BHDDecimal.roundBHD(new Decimal(item.amount)) : remaining;
          if (pay.lte(0) || pay.gt(remaining)) {
            throw new BadRequestError(`Invalid reimbursement amount for bill ${bill.billNumber} (${remaining.toFixed(3)} BHD remaining).`);
          }
          const nextReimb = BHDDecimal.roundBHD(prev.add(pay));
          const nextStatus = nextReimb.gte(tot) ? 'PAID' : 'PARTIALLY_PAID';
          await tx.purchaseBill.update({
            where: { id: bill.id },
            data: { reimbursedAmount: nextReimb.toNumber(), reimbursementStatus: nextStatus },
          });
          totalPayDec = totalPayDec.add(pay);
          settledRecords.push({ ...item, pay, beneficiaryUserId: bill.fundedByUserId, beneficiaryPartyId: bill.fundedByPartyId, beneficiaryLabel: bill.fundedByLabel });
        } else {
          const ep = await assertTenantOwned(
            tx.expensePayment.findFirst({ where: { id: item.sourceId, companyId, isReversed: false } }),
            'ExpensePayment',
            item.sourceId
          );
          if (ep.paymentSource !== expectedFunding) {
            throw new BadRequestError('Expense payment funding source does not match selected reimbursement liability account.');
          }
          const tot = BHDDecimal.roundBHD(new Decimal(ep.amount.toString()));
          const prev = BHDDecimal.roundBHD(new Decimal(ep.reimbursedAmount.toString()));
          const remaining = BHDDecimal.roundBHD(tot.sub(prev));
          const pay = item.amount !== undefined ? BHDDecimal.roundBHD(new Decimal(item.amount)) : remaining;
          if (pay.lte(0) || pay.gt(remaining)) {
            throw new BadRequestError(`Invalid reimbursement amount (${remaining.toFixed(3)} BHD remaining).`);
          }
          const nextReimb = BHDDecimal.roundBHD(prev.add(pay));
          const nextStatus = nextReimb.gte(tot) ? 'PAID' : 'PARTIALLY_PAID';
          await tx.expensePayment.update({
            where: { id: ep.id },
            data: { reimbursedAmount: nextReimb.toNumber(), reimbursementStatus: nextStatus },
          });
          totalPayDec = totalPayDec.add(pay);
          settledRecords.push({ ...item, pay, beneficiaryUserId: ep.fundedByUserId, beneficiaryPartyId: ep.fundedByPartyId, beneficiaryLabel: ep.fundedByLabel });
        }
      }

      const je = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Reimbursement Settlement (${input.liabilityAccountCode})${input.notes ? `: ${input.notes}` : ''}`,
          referenceType: 'REIMBURSEMENT',
          lines: [
            {
              accountCode: input.liabilityAccountCode,
              debit: totalPayDec,
              credit: new Decimal(0),
              description: `Settle ${input.liabilityAccountCode} reimbursement`,
            },
            {
              accountCode: creditCode,
              debit: new Decimal(0),
              credit: totalPayDec,
              description: `Disbursement via ${input.disbursementSource}`,
            },
          ],
        },
        tx
      );

      for (const rec of settledRecords) {
        await tx.reimbursementSettlement.create({
          data: {
            companyId,
            liabilityAccountCode: input.liabilityAccountCode,
            beneficiaryUserId: rec.beneficiaryUserId,
            beneficiaryPartyId: rec.beneficiaryPartyId ?? null,
            beneficiaryLabel: rec.beneficiaryLabel,
            sourceType: rec.sourceType,
            sourceId: rec.sourceId,
            amount: rec.pay.toNumber(),
            disbursementSource: normalizeDisbursementSource(input.disbursementSource),
            journalEntryId: je.id,
            createdById: userId,
            notes: input.notes?.trim() || null,
          },
        });
      }

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'REIMBURSEMENT_SETTLED',
          entityType: 'ReimbursementSettlement',
          entityId: je.id,
          newState: {
            liabilityAccountCode: input.liabilityAccountCode,
            disbursementSource: input.disbursementSource,
            totalAmount: totalPayDec.toNumber(),
            count: settledRecords.length,
          },
        },
      });

      return { journalEntry: je, totalReimbursed: totalPayDec.toNumber(), count: settledRecords.length };
    });
  }

  /**
   * Update or pause a recurring expense.
   */
  static async updateRecurringExpense(
    companyId: string,
    id: string,
    input: UpdateRecurringExpenseInput
  ) {
    const existing = await rawPrisma.recurringExpense.findFirst({
      where: { id, companyId },
    });

    if (!existing) {
      throw new NotFoundError('Recurring Expense', id);
    }

    return rawPrisma.recurringExpense.update({
      where: { id: existing.id },
      data: {
        ...(input.title ? { title: input.title } : {}),
        ...(input.description ? { description: input.description } : {}),
        ...(input.amount ? { amount: BHDDecimal.roundBHD(new Decimal(input.amount)).toNumber() } : {}),
        ...(input.paymentSource ? { paymentSource: input.paymentSource } : {}),
        ...(input.frequency ? { frequency: input.frequency } : {}),
        ...(input.nextExpenseDate ? { nextExpenseDate: new Date(input.nextExpenseDate) } : {}),
        ...(input.status ? { status: input.status } : {}),
      },
      include: {
        category: true,
      },
    });
  }

  private static calculateNextDate(current: Date, frequency: string): Date {
    const next = new Date(current.getTime());
    switch (frequency) {
      case 'DAILY':
        next.setDate(next.getDate() + 1);
        break;
      case 'WEEKLY':
        next.setDate(next.getDate() + 7);
        break;
      case 'MONTHLY':
        next.setMonth(next.getMonth() + 1);
        break;
      case 'QUARTERLY':
        next.setMonth(next.getMonth() + 3);
        break;
      case 'YEARLY':
        next.setFullYear(next.getFullYear() + 1);
        break;
      default:
        next.setMonth(next.getMonth() + 1);
        break;
    }
    return next;
  }

  /**
   * Automatically process due recurring expenses.
   */
  static async processDueRecurringExpenses(companyId: string, userId: string) {
    const today = new Date();
    today.setHours(23, 59, 59, 999);

    const dueList = await rawPrisma.recurringExpense.findMany({
      where: {
        companyId,
        status: 'ACTIVE',
        nextExpenseDate: { lte: today },
      },
      include: {
        category: true,
      },
    });

    const processedExpenses: any[] = [];

    for (const rec of dueList) {
      const amountDec = new Decimal(rec.amount.toString());
      const taxRateDec = new Decimal(rec.taxRate.toString());
      const taxAmountDec = BHDDecimal.roundBHD(amountDec.mul(taxRateDec));

      const expense = await this.createExpense(companyId, userId, {
        categoryId: rec.categoryId,
        description: `[Recurring] ${rec.title}: ${rec.description}`,
        amount: amountDec.toNumber(),
        taxAmount: taxAmountDec.toNumber(),
        paymentMethod: rec.paymentSource === 'CASH' ? 'CASH' : 'BANK_TRANSFER',
        expenseDate: rec.nextExpenseDate.toISOString(),
      });

      const nextDate = this.calculateNextDate(rec.nextExpenseDate, rec.frequency);
      await rawPrisma.recurringExpense.update({
        where: { id: rec.id },
        data: {
          lastExpenseDate: rec.nextExpenseDate,
          nextExpenseDate: nextDate,
        },
      });

      processedExpenses.push({
        recurringExpenseId: rec.id,
        title: rec.title,
        expenseId: expense.id,
        amount: expense.total,
        nextDueDate: nextDate,
      });
    }

    return {
      processedCount: processedExpenses.length,
      items: processedExpenses,
    };
  }
}
