import Decimal from 'decimal.js';
import { Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { JournalService } from '../accounting/journal.service.js';
import {
  CreateExpenseCategoryInput,
  CreateExpenseInput,
  CreateRecurringExpenseInput,
  UpdateRecurringExpenseInput,
} from './expenses.schemas.js';

export class ExpensesService {
  /**
   * List expense categories for a company.
   */
  static async listCategories(companyId: string) {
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
   * Create an expense category.
   */
  static async createCategory(companyId: string, input: CreateExpenseCategoryInput) {
    const existing = await rawPrisma.expenseCategory.findUnique({
      where: { companyId_name: { companyId, name: input.name } },
    });

    if (existing) {
      throw new BadRequestError(`Expense category '${input.name}' already exists.`);
    }

    if (input.defaultAccountId) {
      await assertTenantOwned(
        rawPrisma.account.findFirst({ where: { id: input.defaultAccountId, companyId } }),
        'Default Account',
        input.defaultAccountId
      );
    }

    return rawPrisma.expenseCategory.create({
      data: {
        companyId,
        name: input.name,
        defaultAccountId: input.defaultAccountId,
      },
      include: {
        defaultAccount: true,
      },
    });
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

    // Resolve credit account (source of funds)
    let creditAccountCode = '1010'; // Cash
    if (input.paymentMethod === 'BANK_TRANSFER') {
      creditAccountCode = '1020'; // Bank
    } else if (input.paymentMethod === 'PETTY_CASH') {
      creditAccountCode = '1030'; // Petty cash
    }

    // Resolve debit account (expense category or fallback 6060)
    const debitAccountCode = category.defaultAccount?.code || '6060';

    return rawPrisma.$transaction(async (tx) => {
      // 1. Double-Entry Journal Lines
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

      // Post Journal Entry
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

      // 2. Create Expense Record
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
        },
        include: {
          category: true,
          supplier: true,
          journalEntry: true,
        },
      });

      // 3. Audit Log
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
          },
        },
      });

      return expense;
    });
  }

  /**
   * List direct expenses with category and date range filters.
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
        include: {
          category: true,
          supplier: true,
          journalEntry: true,
        },
        orderBy: { expenseDate: 'desc' },
        take: limit,
        skip: offset,
      }),
      rawPrisma.expense.count({ where }),
    ]);

    return { total, limit, offset, expenses };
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
  static async createRecurringExpense(companyId: string, input: CreateRecurringExpenseInput) {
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

  /**
   * Calculate subsequent due date based on frequency.
   */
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
   * Logs expenses and advances recurring dates.
   */
  static async processDueRecurringExpenses(companyId: string, userId: string) {
    const today = new Date();
    // End of current day in local/Bahrain time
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

      // Record direct expense
      const expense = await this.createExpense(companyId, userId, {
        categoryId: rec.categoryId,
        description: `[Recurring] ${rec.title}: ${rec.description}`,
        amount: amountDec.toNumber(),
        taxAmount: taxAmountDec.toNumber(),
        paymentMethod: rec.paymentSource === 'CASH' ? 'CASH' : 'BANK_TRANSFER',
        expenseDate: rec.nextExpenseDate.toISOString(),
      });

      // Advance schedule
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
