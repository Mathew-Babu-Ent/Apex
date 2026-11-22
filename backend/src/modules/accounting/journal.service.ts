import Decimal from 'decimal.js';
import { Prisma, PrismaClient } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError, UnbalancedLedgerError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { JournalLineDraft } from '../transactions/transaction.types.js';

export interface PostJournalEntryInput {
  companyId: string;
  userId: string;
  description: string;
  referenceType?: string; // SALE, INVOICE, EXPENSE, MANUAL, REVERSAL
  referenceId?: string;
  transactionDate?: Date;
  ruleVersion?: number;
  lines: JournalLineDraft[];
}

export interface EditJournalEntryInput {
  companyId: string;
  userId: string;
  entryId: string;
  description?: string;
  transactionDate?: Date;
  lines: JournalLineDraft[];
  reasonNote: string;
}

export interface LiquidityTransferInput {
  companyId: string;
  userId: string;
  fromAccountCode: string;
  toAccountCode: string;
  amount: Decimal | number;
  description?: string;
}

export class JournalService {
  /**
   * Concurrency-safe atomic generation of sequential journal entry number.
   * e.g. "JE-2026-0001"
   */
  static async getNextEntryNumber(
    companyId: string,
    tx: Prisma.TransactionClient = rawPrisma
  ): Promise<string> {
    const currentYear = new Date().getFullYear();

    const sequence = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: 'JOURNAL_ENTRY',
          year: currentYear,
        },
      },
      update: {
        currentValue: { increment: 1 },
      },
      create: {
        companyId,
        docType: 'JOURNAL_ENTRY',
        year: currentYear,
        currentValue: 1,
      },
    });

    const padded = sequence.currentValue.toString().padStart(4, '0');
    return `JE-${currentYear}-${padded}`;
  }

  /**
   * Post an immutable balanced journal entry.
   */
  static async postEntry(
    input: PostJournalEntryInput,
    tx: Prisma.TransactionClient = rawPrisma
  ) {
    if (input.lines.length < 2) {
      throw new BadRequestError('A journal entry must contain at least two lines (double-entry).');
    }

    // 1. Calculate total debits & credits using exact decimal arithmetic
    let totalDebit = new Decimal(0);
    let totalCredit = new Decimal(0);

    for (const line of input.lines) {
      const d = BHDDecimal.roundBHD(line.debit);
      const c = BHDDecimal.roundBHD(line.credit);
      totalDebit = totalDebit.add(d);
      totalCredit = totalCredit.add(c);
    }

    // 2. Strict Invariant: SUM(Debit) == SUM(Credit)
    try {
      BHDDecimal.assertBalanced(totalDebit, totalCredit, input.description);
    } catch (err: unknown) {
      throw new UnbalancedLedgerError((err as Error).message);
    }

    // 3. Resolve Account Codes to Account IDs for this company
    const accountCodes = Array.from(new Set(input.lines.map((l) => l.accountCode)));
    const accounts = await tx.account.findMany({
      where: {
        companyId: input.companyId,
        code: { in: accountCodes },
      },
    });

    const accountMap = new Map<string, string>();
    for (const acc of accounts) {
      if (!acc.isActive) {
        throw new BadRequestError(`Ledger Account '${acc.code} ${acc.name}' is inactive and cannot receive postings.`);
      }
      accountMap.set(acc.code, acc.id);
    }

    for (const code of accountCodes) {
      if (!accountMap.has(code)) {
        throw new NotFoundError(`Ledger Account with code '${code}' in this company`);
      }
    }

    // 4. Generate sequential entry number
    const entryNumber = await this.getNextEntryNumber(input.companyId, tx);

    // 5. Insert Journal Header and Lines
    const entry = await tx.journalEntry.create({
      data: {
        companyId: input.companyId,
        entryNumber,
        referenceType: input.referenceType,
        referenceId: input.referenceId,
        description: input.description,
        transactionDate: input.transactionDate || new Date(),
        status: 'POSTED',
        ruleVersion: input.ruleVersion || 1,
        createdById: input.userId,
        lines: {
          create: input.lines.map((l) => ({
            accountId: accountMap.get(l.accountCode)!,
            debit: BHDDecimal.roundBHD(l.debit).toNumber(),
            credit: BHDDecimal.roundBHD(l.credit).toNumber(),
            description: l.description,
          })),
        },
      },
      include: {
        lines: {
          include: {
            account: true,
          },
        },
        createdBy: {
          select: { id: true, fullName: true, email: true },
        },
      },
    });

    return entry;
  }

  /**
   * Reverse a posted journal entry (Strict GAAP/IFRS Reversal).
   * Does NOT delete or edit the historical entry; posts a compensating entry with debits/credits swapped.
   */
  static async reverseEntry(
    companyId: string,
    userId: string,
    entryId: string,
    reason: string
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const original = await tx.journalEntry.findFirst({
        where: { id: entryId, companyId },
        include: {
          lines: {
            include: {
              account: true,
            },
          },
        },
      });

      if (!original) {
        throw new NotFoundError('Journal Entry', entryId);
      }

      if (original.status !== 'POSTED') {
        throw new BadRequestError(`Cannot reverse entry '${original.entryNumber}' with status ${original.status}.`);
      }

      if (original.reversalPairId) {
        throw new BadRequestError(`Journal entry '${original.entryNumber}' has already been reversed.`);
      }

      // Generate reversing lines (Swap debits and credits)
      const reversingLines: JournalLineDraft[] = original.lines.map((line) => ({
        accountCode: line.account.code,
        debit: new Decimal(line.credit.toString()), // Credit becomes Debit
        credit: new Decimal(line.debit.toString()), // Debit becomes Credit
        description: `Reversal of ${original.entryNumber}: ${line.description || original.description}`,
      }));

      // Post the reversing entry
      const reversalEntry = await this.postEntry(
        {
          companyId,
          userId,
          description: `REVERSAL of ${original.entryNumber} - Reason: ${reason}`,
          referenceType: 'REVERSAL',
          referenceId: original.id,
          lines: reversingLines,
        },
        tx
      );

      // Update original entry with reversal references
      await tx.journalEntry.update({
        where: { id: original.id },
        data: {
          status: 'REVERSED',
          reversedById: userId,
          reversalPairId: reversalEntry.id,
        },
      });

      // Update the reversal entry with cross-reference
      await tx.journalEntry.update({
        where: { id: reversalEntry.id },
        data: {
          reversalPairId: original.id,
        },
      });

      // Audit Log
      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'JOURNAL_ENTRY_REVERSED',
          entityType: 'JournalEntry',
          entityId: original.id,
          previousState: { entryNumber: original.entryNumber, status: 'POSTED' },
          newState: {
            status: 'REVERSED',
            reversalEntryNumber: reversalEntry.entryNumber,
            reason,
          },
        },
      });

      return {
        originalEntryNumber: original.entryNumber,
        reversalEntryNumber: reversalEntry.entryNumber,
        status: 'REVERSED',
        reversalEntry,
      };
    });
  }

  /**
   * List journal entries for a company with pagination and filters.
   */
  static async listEntries(
    companyId: string,
    limit = 50,
    offset = 0,
    filter?: { search?: string; startDate?: Date; endDate?: Date; status?: string }
  ) {
    const where: any = { companyId };
    if (filter?.status) {
      where.status = filter.status;
    }
    if (filter?.startDate || filter?.endDate) {
      where.transactionDate = {};
      if (filter.startDate) where.transactionDate.gte = filter.startDate;
      if (filter.endDate) where.transactionDate.lte = filter.endDate;
    }
    if (filter?.search && filter.search.trim()) {
      const q = filter.search.trim();
      where.OR = [
        { entryNumber: { contains: q, mode: 'insensitive' } },
        { description: { contains: q, mode: 'insensitive' } },
        { referenceType: { contains: q, mode: 'insensitive' } },
        { referenceId: { contains: q, mode: 'insensitive' } },
      ];
    }

    const [entries, total] = await Promise.all([
      rawPrisma.journalEntry.findMany({
        where,
        include: {
          lines: {
            include: {
              account: {
                select: { id: true, code: true, name: true, category: true },
              },
            },
          },
          createdBy: {
            select: { id: true, fullName: true, email: true },
          },
          reversedBy: {
            select: { id: true, fullName: true, email: true },
          },
          editAudits: {
            include: {
              editedBy: {
                select: { id: true, fullName: true, email: true },
              },
            },
            orderBy: { timestamp: 'desc' },
          },
        },
        orderBy: { postingDate: 'desc' },
        take: limit,
        skip: offset,
      }),
      rawPrisma.journalEntry.count({ where }),
    ]);

    return {
      total,
      limit,
      offset,
      entries: entries.map((e) => ({
        ...e,
        date: e.transactionDate,
      })),
    };
  }

  /**
   * Get single journal entry by ID.
   */
  static async getEntryById(companyId: string, entryId: string) {
    const entry = await rawPrisma.journalEntry.findFirst({
      where: { id: entryId, companyId },
      include: {
        lines: {
          include: {
            account: true,
          },
        },
        createdBy: {
          select: { id: true, fullName: true, email: true },
        },
        reversedBy: {
          select: { id: true, fullName: true, email: true },
        },
        reversalPair: {
          select: { id: true, entryNumber: true, status: true },
        },
      },
    });

    if (!entry) {
      throw new NotFoundError('Journal Entry', entryId);
    }

    return entry;
  }

  /**
   * Edit an existing journal entry and record full audit revision history.
   * Strictly enforces double-entry invariant (Debits == Credits).
   */
  static async editEntry(input: EditJournalEntryInput) {
    if (input.lines.length < 2) {
      throw new BadRequestError('A journal entry must contain at least two lines (double-entry).');
    }

    if (!input.reasonNote || input.reasonNote.trim().length === 0) {
      throw new BadRequestError('A reason note is required when editing a posted journal entry.');
    }

    // 1. Calculate & verify balanced debits and credits
    let totalDebit = new Decimal(0);
    let totalCredit = new Decimal(0);

    for (const line of input.lines) {
      const d = BHDDecimal.roundBHD(line.debit);
      const c = BHDDecimal.roundBHD(line.credit);
      totalDebit = totalDebit.add(d);
      totalCredit = totalCredit.add(c);
    }

    try {
      BHDDecimal.assertBalanced(totalDebit, totalCredit, input.description || 'Journal Edit');
    } catch (err: unknown) {
      throw new UnbalancedLedgerError((err as Error).message);
    }

    return rawPrisma.$transaction(async (tx) => {
      // 2. Fetch original journal entry
      const original = await tx.journalEntry.findFirst({
        where: { id: input.entryId, companyId: input.companyId },
        include: {
          lines: {
            include: {
              account: true,
            },
          },
        },
      });

      if (!original) {
        throw new NotFoundError('Journal Entry', input.entryId);
      }

      if (original.status === 'REVERSED') {
        throw new BadRequestError(`Cannot edit journal entry '${original.entryNumber}' because it has been reversed.`);
      }

      // 3. Resolve Account Codes to Account IDs
      const accountCodes = Array.from(new Set(input.lines.map((l) => l.accountCode)));
      const accounts = await tx.account.findMany({
        where: {
          companyId: input.companyId,
          code: { in: accountCodes },
        },
      });

      const accountMap = new Map<string, string>();
      for (const acc of accounts) {
        accountMap.set(acc.code, acc.id);
      }

      for (const code of accountCodes) {
        if (!accountMap.has(code)) {
          throw new NotFoundError(`Ledger Account with code '${code}'`);
        }
      }

      // 4. Capture prior snapshot
      const previousSnapshot = {
        description: original.description,
        transactionDate: original.transactionDate,
        lines: original.lines.map((l) => ({
          accountCode: l.account.code,
          accountName: l.account.name,
          debit: l.debit.toString(),
          credit: l.credit.toString(),
          description: l.description,
        })),
      };

      const newSnapshot = {
        description: input.description ?? original.description,
        transactionDate: input.transactionDate ?? original.transactionDate,
        lines: input.lines.map((l) => ({
          accountCode: l.accountCode,
          debit: BHDDecimal.roundBHD(l.debit).toString(),
          credit: BHDDecimal.roundBHD(l.credit).toString(),
          description: l.description,
        })),
      };

      // 5. Create JournalEditAudit record
      await tx.journalEditAudit.create({
        data: {
          journalEntryId: original.id,
          editedById: input.userId,
          reasonNote: input.reasonNote,
          previousSnapshot,
          newSnapshot,
        },
      });

      // 6. Delete old lines and insert new lines
      await tx.journalLine.deleteMany({
        where: { journalEntryId: original.id },
      });

      const updated = await tx.journalEntry.update({
        where: { id: original.id },
        data: {
          description: input.description ?? original.description,
          transactionDate: input.transactionDate ?? original.transactionDate,
          lines: {
            create: input.lines.map((l) => ({
              accountId: accountMap.get(l.accountCode)!,
              debit: BHDDecimal.roundBHD(l.debit).toNumber(),
              credit: BHDDecimal.roundBHD(l.credit).toNumber(),
              description: l.description,
            })),
          },
        },
        include: {
          lines: {
            include: {
              account: true,
            },
          },
          createdBy: {
            select: { id: true, fullName: true, email: true },
          },
        },
      });

      // 7. Write to AuditLog
      await tx.auditLog.create({
        data: {
          companyId: input.companyId,
          userId: input.userId,
          action: 'JOURNAL_ENTRY_EDITED',
          entityType: 'JournalEntry',
          entityId: original.id,
          previousState: previousSnapshot,
          newState: {
            ...newSnapshot,
            reasonNote: input.reasonNote,
          },
        },
      });

      return updated;
    });
  }

  /**
   * Get audit revision history for a journal entry.
   */
  static async getAuditHistory(companyId: string, entryId: string) {
    const entry = await rawPrisma.journalEntry.findFirst({
      where: { id: entryId, companyId },
    });

    if (!entry) {
      throw new NotFoundError('Journal Entry', entryId);
    }

    const audits = await rawPrisma.journalEditAudit.findMany({
      where: { journalEntryId: entryId },
      include: {
        editedBy: {
          select: { id: true, fullName: true, email: true },
        },
      },
      orderBy: { timestamp: 'desc' },
    });

    return {
      entryId,
      entryNumber: entry.entryNumber,
      totalRevisions: audits.length,
      audits,
    };
  }

  /**
   * Perform internal liquidity transfer between Cash (1010) and Bank (1020).
   */
  static async transferLiquidity(input: LiquidityTransferInput) {
    if (input.fromAccountCode === input.toAccountCode) {
      throw new BadRequestError('Source and destination accounts must be different for a transfer.');
    }

    const decAmount = BHDDecimal.roundBHD(new Decimal(input.amount.toString()));
    if (decAmount.lte(0)) {
      throw new BadRequestError('Transfer amount must be greater than 0.');
    }

    const description =
      input.description ||
      `Internal Liquidity Transfer: ${input.fromAccountCode} -> ${input.toAccountCode} (${decAmount.toFixed(3)} BHD)`;

    // Double entry:
    // Debit destination account (Increases Asset)
    // Credit source account (Decreases Asset)
    return this.postEntry({
      companyId: input.companyId,
      userId: input.userId,
      description,
      referenceType: 'TRANSFER',
      lines: [
        {
          accountCode: input.toAccountCode,
          debit: decAmount,
          credit: new Decimal(0),
          description: `Transfer in from Account ${input.fromAccountCode}`,
        },
        {
          accountCode: input.fromAccountCode,
          debit: new Decimal(0),
          credit: decAmount,
          description: `Transfer out to Account ${input.toAccountCode}`,
        },
      ],
    });
  }

  /**
   * Get ledger lines for a specific account with optional category / date range filtering.
   */
  static async getAccountLedger(
    companyId: string,
    accountId: string,
    filters?: {
      startDate?: Date;
      endDate?: Date;
      limit?: number;
      offset?: number;
    }
  ) {
    const account = await rawPrisma.account.findFirst({
      where: { id: accountId, companyId },
    });

    if (!account) {
      throw new NotFoundError('Account', accountId);
    }

    const whereClause: Prisma.JournalLineWhereInput = {
      accountId,
      journalEntry: {
        companyId,
        status: { in: ['POSTED', 'REVERSED'] },
        ...(filters?.startDate || filters?.endDate
          ? {
              transactionDate: {
                ...(filters?.startDate ? { gte: filters.startDate } : {}),
                ...(filters?.endDate ? { lte: filters.endDate } : {}),
              },
            }
          : {}),
      },
    };

    const limit = filters?.limit ?? 50;
    const offset = filters?.offset ?? 0;

    const [lines, total] = await Promise.all([
      rawPrisma.journalLine.findMany({
        where: whereClause,
        include: {
          journalEntry: {
            select: {
              id: true,
              entryNumber: true,
              transactionDate: true,
              postingDate: true,
              description: true,
              referenceType: true,
              referenceId: true,
            },
          },
        },
        orderBy: {
          journalEntry: { transactionDate: 'desc' },
        },
        take: limit,
        skip: offset,
      }),
      rawPrisma.journalLine.count({ where: whereClause }),
    ]);

    let totalDebit = new Decimal(0);
    let totalCredit = new Decimal(0);

    for (const l of lines) {
      totalDebit = totalDebit.add(new Decimal(l.debit.toString()));
      totalCredit = totalCredit.add(new Decimal(l.credit.toString()));
    }

    return {
      account,
      total,
      limit,
      offset,
      summary: {
        totalDebit: totalDebit.toFixed(3),
        totalCredit: totalCredit.toFixed(3),
        netBalance: account.normalBalance === 'DEBIT'
          ? totalDebit.sub(totalCredit).toFixed(3)
          : totalCredit.sub(totalDebit).toFixed(3),
      },
      lines,
    };
  }
}
