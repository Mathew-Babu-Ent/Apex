import Decimal from 'decimal.js';
import { AccountCategory, NormalBalance, Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { JournalService } from '../accounting/journal.service.js';
import {
  CreateExpenseCategoryInput,
  CreateExpenseInput,
  CreateRecurringExpenseInput,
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

  /**
   * Create an expense category with automatic ledger account resolution (`6090 Other Expenses` fallback).
   */
  static async createCategory(companyId: string, input: CreateExpenseCategoryInput) {
    const existing = await rawPrisma.expenseCategory.findUnique({
      where: { companyId_name: { companyId, name: input.name } },
    });

    if (existing) {
      throw new BadRequestError(`Expense category '${input.name}' already exists.`);
    }

    let resolvedDefaultAccountId = input.defaultAccountId;
    if (resolvedDefaultAccountId) {
      await assertTenantOwned(
        rawPrisma.account.findFirst({ where: { id: resolvedDefaultAccountId, companyId } }),
        'Default Account',
        resolvedDefaultAccountId
      );
    } else {
      const targetCode = this.inferAccountCode(input.name);
      if (targetCode === '6090') {
        const otherAcc = await this.ensureOtherAccountExists(companyId);
        resolvedDefaultAccountId = otherAcc.id;
      } else {
        const acc = await rawPrisma.account.findUnique({
          where: { companyId_code: { companyId, code: targetCode } },
        });
        resolvedDefaultAccountId = acc?.id ?? (await this.ensureOtherAccountExists(companyId)).id;
      }
    }

    return rawPrisma.expenseCategory.create({
      data: {
        companyId,
        name: input.name,
        defaultAccountId: resolvedDefaultAccountId,
      },
      include: {
        defaultAccount: true,
      },
    });
  }

  private static creditCodeForMethod(method: string): string {
    if (method === 'BANK_TRANSFER') return '1020';
    if (method === 'PETTY_CASH') return '1030';
    return '1010';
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

    const expenseDate = input.expenseDate ? new Date(input.expenseDate) : new Date();
    const amountDec = BHDDecimal.roundBHD(new Decimal(input.amount));
    const taxDec = BHDDecimal.roundBHD(new Decimal(input.taxAmount ?? 0));
    const totalDec = amountDec.add(taxDec);
    const creditAccountCode = this.creditCodeForMethod(input.paymentMethod);

    return rawPrisma.$transaction(async (tx) => {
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
        description: `Disbursement via ${input.paymentMethod} for ${category.name}`,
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
          companyId,
          categoryId: category.id,
          supplierId: input.supplierId,
          journalEntryId: journalEntry.id,
          amount: amountDec.toNumber(),
          taxAmount: taxDec.toNumber(),
          total: totalDec.toNumber(),
          paymentMethod: input.paymentMethod,
          expenseDate,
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
          journalEntryId: true,
          amount: true,
          taxAmount: true,
          total: true,
          paymentMethod: true,
          expenseDate: true,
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
        },
      });
      if (!existing) {
        throw new NotFoundError('Expense', expenseId);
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
      const description = input.description ?? existing.description;
      const creditAccountCode = this.creditCodeForMethod(paymentMethod);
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
            description: `Disbursement via ${paymentMethod} for ${category.name}`,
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
              })),
            },
          },
        });
      }

      const updated = await tx.expense.update({
        where: { id: existing.id },
        data: {
          categoryId: category.id,
          description,
          amount: amountDec.toNumber(),
          taxAmount: taxDec.toNumber(),
          total: totalDec.toNumber(),
          paymentMethod,
          ...(input.receiptFileName !== undefined ? { receiptFileName: input.receiptFileName } : {}),
          ...(input.receiptFileData !== undefined ? { receiptFileData: input.receiptFileData } : {}),
        },
        select: {
          id: true,
          companyId: true,
          categoryId: true,
          supplierId: true,
          journalEntryId: true,
          amount: true,
          taxAmount: true,
          total: true,
          paymentMethod: true,
          expenseDate: true,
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
        },
      });
      if (!existing) throw new NotFoundError('Expense', expenseId);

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
          journalEntryId: true,
          amount: true,
          taxAmount: true,
          total: true,
          paymentMethod: true,
          expenseDate: true,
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
      },
      include: {
        category: true,
      },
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
