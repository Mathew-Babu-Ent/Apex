import Decimal from 'decimal.js';
import { Prisma, ReconciliationStatus } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, ConflictError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { MAX_STATEMENT_LINES, ParsedStatementLine, parseStatementContent } from './statement-parser.js';
import { CreateReconciliationInput, ImportStatementInput } from './reconciliation.schemas.js';

const LINE_DETAIL_INCLUDE = {
  journalLine: {
    include: {
      account: { select: { id: true, code: true, name: true } },
      journalEntry: {
        select: {
          id: true,
          entryNumber: true,
          transactionDate: true,
          description: true,
          referenceType: true,
          referenceId: true,
          status: true,
        },
      },
    },
  },
} as const;

export class ReconciliationService {
  /**
   * Concurrency-safe gapless reconciliation sequence (`BR-YYYY-XXXX`).
   */
  private static async getNextReconciliationNumber(
    companyId: string,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string> {
    const currentYear = new Date().getFullYear();
    const seq = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: 'BANK_RECONCILIATION',
          year: currentYear,
        },
      },
      update: { currentValue: { increment: 1 } },
      create: {
        companyId,
        docType: 'BANK_RECONCILIATION',
        year: currentYear,
        currentValue: 1,
      },
    });
    return `BR-${currentYear}-${seq.currentValue.toString().padStart(4, '0')}`;
  }

  /**
   * Computes posted Bank GL balance for `accountId` up to the end of `statementDate` (UTC).
   */
  private static async computeAccountLedgerBalance(
    companyId: string,
    accountId: string,
    normalBalance: 'DEBIT' | 'CREDIT',
    statementDate: Date,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<Decimal> {
    const endOfDay = new Date(
      Date.UTC(statementDate.getUTCFullYear(), statementDate.getUTCMonth(), statementDate.getUTCDate(), 23, 59, 59, 999)
    );

    const agg = await tx.journalLine.aggregate({
      where: {
        accountId,
        journalEntry: {
          companyId,
          status: { in: ['POSTED', 'REVERSED'] },
          transactionDate: { lte: endOfDay },
        },
      },
      _sum: { debit: true, credit: true },
    });

    const totalDebit = new Decimal((agg._sum.debit ?? 0).toString());
    const totalCredit = new Decimal((agg._sum.credit ?? 0).toString());
    const net = normalBalance === 'DEBIT' ? totalDebit.sub(totalCredit) : totalCredit.sub(totalDebit);
    return BHDDecimal.roundBHD(net);
  }

  /**
   * Recomputes `ledgerBalance`, `clearedBalance` (matched lines net), and `difference` (`statementBalance - ledgerBalance`).
   */
  static async recalculateHeaderInTx(
    tx: Prisma.TransactionClient,
    companyId: string,
    reconciliationId: string
  ) {
    const rec = await tx.bankReconciliation.findFirst({
      where: { id: reconciliationId, companyId },
      include: {
        bankAccount: true,
        lines: true,
      },
    });
    if (!rec) {
      throw new NotFoundError('Bank Reconciliation', reconciliationId);
    }

    const ledgerBalance = await this.computeAccountLedgerBalance(
      companyId,
      rec.bankAccountId,
      rec.bankAccount.normalBalance,
      rec.statementDate,
      tx
    );

    const matchedSum = rec.lines
      .filter((l) => l.isMatched)
      .reduce((acc, l) => acc.add(new Decimal(l.amount.toString())), new Decimal(0));
    const clearedBalance = BHDDecimal.roundBHD(matchedSum);
    const statementBalance = BHDDecimal.roundBHD(new Decimal(rec.statementBalance.toString()));
    const difference = BHDDecimal.roundBHD(statementBalance.sub(ledgerBalance));

    await tx.bankReconciliation.update({
      where: { id: rec.id },
      data: {
        ledgerBalance: ledgerBalance.toNumber(),
        clearedBalance: clearedBalance.toNumber(),
        difference: difference.toNumber(),
      },
    });
  }

  /**
   * Resolves validated statement lines from raw CSV/OFX text or structured JSON lines.
   */
  private static resolveInputLines(
    input: { rawStatement?: string; format?: 'CSV' | 'OFX' | 'AUTO'; lines?: CreateReconciliationInput['lines'] }
  ): ParsedStatementLine[] {
    if (input.rawStatement && input.rawStatement.trim().length > 0) {
      return parseStatementContent(input.rawStatement, input.format ?? 'AUTO');
    }
    if (input.lines && input.lines.length > 0) {
      return input.lines.map((l, idx) => {
        const dt = new Date(l.transactionDate);
        if (Number.isNaN(dt.getTime())) {
          throw new BadRequestError(`Statement line ${idx + 1}: invalid date "${l.transactionDate}".`);
        }
        return {
          ...(l.id ? { id: l.id } : {}),
          transactionDate: new Date(Date.UTC(dt.getUTCFullYear(), dt.getUTCMonth(), dt.getUTCDate())),
          reference: l.reference?.trim() || null,
          description: l.description?.trim() || null,
          amount: BHDDecimal.roundBHD(l.amount),
        };
      });
    }
    return [];
  }

  /**
   * Lists company Bank Reconciliations with matched/unmatched line summary counts.
   */
  static async listReconciliations(
    companyId: string,
    opts: { bankAccountId?: string; status?: 'IN_PROGRESS' | 'COMPLETED'; limit: number; offset: number }
  ) {
    const where: Prisma.BankReconciliationWhereInput = { companyId };
    if (opts.bankAccountId) where.bankAccountId = opts.bankAccountId;
    if (opts.status) where.status = opts.status;

    const [reconciliations, total] = await Promise.all([
      rawPrisma.bankReconciliation.findMany({
        where,
        include: {
          bankAccount: { select: { id: true, code: true, name: true, category: true } },
          lines: { select: { id: true, isMatched: true } },
        },
        orderBy: [{ statementDate: 'desc' }, { createdAt: 'desc' }],
        take: opts.limit,
        skip: opts.offset,
      }),
      rawPrisma.bankReconciliation.count({ where }),
    ]);

    return {
      reconciliations: reconciliations.map((rec) => {
        const totalLines = rec.lines.length;
        const matchedLines = rec.lines.filter((l) => l.isMatched).length;
        return {
          ...rec,
          totalLines,
          matchedLines,
          unmatchedLines: totalLines - matchedLines,
        };
      }),
      total,
    };
  }

  /**
   * Fetches full reconciliation detail including statement lines and eligible unmatched GL lines for `bankAccountId`.
   */
  static async getReconciliationById(companyId: string, reconciliationId: string) {
    const rec = await assertTenantOwned(
      rawPrisma.bankReconciliation.findFirst({
        where: { id: reconciliationId, companyId },
        include: {
          bankAccount: { select: { id: true, code: true, name: true, normalBalance: true } },
          lines: {
            include: LINE_DETAIL_INCLUDE,
            orderBy: [{ transactionDate: 'asc' }, { id: 'asc' }],
          },
        },
      }),
      'Bank Reconciliation',
      reconciliationId
    );

    const endOfDay = new Date(
      Date.UTC(
        rec.statementDate.getUTCFullYear(),
        rec.statementDate.getUTCMonth(),
        rec.statementDate.getUTCDate(),
        23,
        59,
        59,
        999
      )
    );

    // Exclude GL lines already matched in this session or locked inside any COMPLETED reconciliation
    const lockedElsewhere = await rawPrisma.bankReconciliationLine.findMany({
      where: {
        journalLineId: { not: null },
        reconciliation: {
          companyId,
          OR: [{ id: rec.id }, { status: ReconciliationStatus.COMPLETED }],
        },
      },
      select: { journalLineId: true },
    });
    const usedIds = new Set(lockedElsewhere.map((r) => r.journalLineId!).filter(Boolean));

    const bookCandidates = await rawPrisma.journalLine.findMany({
      where: {
        accountId: rec.bankAccountId,
        journalEntry: {
          companyId,
          status: { in: ['POSTED', 'REVERSED'] },
          transactionDate: { lte: endOfDay },
        },
      },
      include: {
        journalEntry: {
          select: {
            id: true,
            entryNumber: true,
            transactionDate: true,
            description: true,
            referenceType: true,
            referenceId: true,
            status: true,
          },
        },
      },
      orderBy: [{ journalEntry: { transactionDate: 'asc' } }, { id: 'asc' }],
      take: 500,
    });

    const unmatchedBookLines = bookCandidates
      .filter((jl) => !usedIds.has(jl.id))
      .map((jl) => {
        const debit = new Decimal(jl.debit.toString());
        const credit = new Decimal(jl.credit.toString());
        const signedAmount =
          rec.bankAccount.normalBalance === 'DEBIT'
            ? BHDDecimal.roundBHD(debit.sub(credit)).toNumber()
            : BHDDecimal.roundBHD(credit.sub(debit)).toNumber();
        return {
          id: jl.id,
          journalEntryId: jl.journalEntryId,
          entryNumber: jl.journalEntry.entryNumber,
          transactionDate: jl.journalEntry.transactionDate,
          description: jl.description || jl.journalEntry.description,
          referenceType: jl.journalEntry.referenceType,
          referenceId: jl.journalEntry.referenceId,
          status: jl.journalEntry.status,
          debit: debit.toNumber(),
          credit: credit.toNumber(),
          signedAmount,
        };
      });

    return {
      reconciliation: rec,
      unmatchedBookLines,
    };
  }

  /**
   * Starts a new reconciliation session, snapshots Bank GL balance (`1020` by default),
   * optionally parses CSV/OFX statement lines, and runs 1-to-1 deterministic auto-matching.
   */
  static async createReconciliation(
    companyId: string,
    userId: string,
    input: CreateReconciliationInput,
    overrideId?: string
  ) {
    const bankAccount = input.bankAccountId
      ? await assertTenantOwned(
          rawPrisma.account.findFirst({ where: { id: input.bankAccountId, companyId } }),
          'Bank Account',
          input.bankAccountId
        )
      : await assertTenantOwned(
          rawPrisma.account.findFirst({ where: { companyId, code: '1020' } }),
          'Default Bank Account (1020)',
          '1020'
        );

    if (!bankAccount.isActive) {
      throw new BadRequestError(`Account ${bankAccount.code} (${bankAccount.name}) is inactive.`);
    }
    if (bankAccount.category !== 'ASSET') {
      throw new BadRequestError('Bank reconciliation can only be performed on Asset liquid accounts (e.g. 1020 Bank).');
    }

    const parsedDate = new Date(input.statementDate);
    if (Number.isNaN(parsedDate.getTime())) {
      throw new BadRequestError('Invalid statementDate format.');
    }
    const statementDate = new Date(
      Date.UTC(parsedDate.getUTCFullYear(), parsedDate.getUTCMonth(), parsedDate.getUTCDate())
    );
    const statementBalance = BHDDecimal.roundBHD(input.statementBalance);
    const parsedLines = this.resolveInputLines(input);

    const created = await rawPrisma.$transaction(async (tx) => {
      const reconciliationNumber = await this.getNextReconciliationNumber(companyId, tx);
      const ledgerBalance = await this.computeAccountLedgerBalance(
        companyId,
        bankAccount.id,
        bankAccount.normalBalance,
        statementDate,
        tx
      );
      const difference = BHDDecimal.roundBHD(statementBalance.sub(ledgerBalance));

      const rec = await tx.bankReconciliation.create({
        data: {
          ...(overrideId ? { id: overrideId } : {}),
          companyId,
          bankAccountId: bankAccount.id,
          reconciliationNumber,
          statementDate,
          statementBalance: statementBalance.toNumber(),
          ledgerBalance: ledgerBalance.toNumber(),
          clearedBalance: 0,
          difference: difference.toNumber(),
          notes: input.notes?.trim() || null,
          status: ReconciliationStatus.IN_PROGRESS,
          createdById: userId,
          lines:
            parsedLines.length > 0
              ? {
                  create: parsedLines.map((l) => ({
                    ...(l.id ? { id: l.id } : {}),
                    transactionDate: l.transactionDate,
                    reference: l.reference,
                    description: l.description,
                    amount: l.amount.toNumber(),
                    isMatched: false,
                  })),
                }
              : undefined,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'BANK_RECONCILIATION_CREATED',
          entityType: 'BankReconciliation',
          entityId: rec.id,
          newState: {
            reconciliationNumber,
            bankAccountCode: bankAccount.code,
            statementBalance: statementBalance.toNumber(),
            ledgerBalance: ledgerBalance.toNumber(),
            importedLines: parsedLines.length,
          },
        },
      });

      return rec;
    });

    if (input.autoMatch && parsedLines.length > 0) {
      await this.autoMatch(companyId, userId, created.id);
    }

    return this.getReconciliationById(companyId, created.id);
  }

  /**
   * Appends parsed CSV/OFX lines or explicit statement rows to an `IN_PROGRESS` reconciliation.
   */
  static async importStatementLines(
    companyId: string,
    userId: string,
    reconciliationId: string,
    input: ImportStatementInput
  ) {
    const rec = await assertTenantOwned(
      rawPrisma.bankReconciliation.findFirst({
        where: { id: reconciliationId, companyId },
        include: { _count: { select: { lines: true } } },
      }),
      'Bank Reconciliation',
      reconciliationId
    );

    if (rec.status !== ReconciliationStatus.IN_PROGRESS) {
      throw new ConflictError('Cannot import lines into a COMPLETED reconciliation.');
    }

    const parsedLines = this.resolveInputLines(input);
    if (parsedLines.length === 0) {
      throw new BadRequestError('No valid statement lines found to import.');
    }
    if (rec._count.lines + parsedLines.length > MAX_STATEMENT_LINES) {
      throw new BadRequestError(
        `Importing ${parsedLines.length} lines would exceed the ${MAX_STATEMENT_LINES}-line limit per reconciliation.`
      );
    }

    await rawPrisma.$transaction(async (tx) => {
      await tx.bankReconciliationLine.createMany({
        data: parsedLines.map((l) => ({
          ...(l.id ? { id: l.id } : {}),
          reconciliationId: rec.id,
          transactionDate: l.transactionDate,
          reference: l.reference,
          description: l.description,
          amount: l.amount.toNumber(),
          isMatched: false,
        })),
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'BANK_STATEMENT_IMPORTED',
          entityType: 'BankReconciliation',
          entityId: rec.id,
          newState: { importedCount: parsedLines.length },
        },
      });

      await this.recalculateHeaderInTx(tx, companyId, rec.id);
    });

    if (input.autoMatch) {
      await this.autoMatch(companyId, userId, rec.id);
    }

    return this.getReconciliationById(companyId, rec.id);
  }

  /**
   * Deterministically auto-matches unmatched statement rows to unmatched Bank GL (`JournalLine`) entries.
   * Matches require exact 3-decimal BHD amount equality and within +/- 7 days (preferring reference match & closest date).
   */
  static async autoMatch(companyId: string, userId: string, reconciliationId: string) {
    const detail = await this.getReconciliationById(companyId, reconciliationId);
    const rec = detail.reconciliation;
    if (rec.status !== ReconciliationStatus.IN_PROGRESS) {
      throw new ConflictError('Cannot auto-match a COMPLETED reconciliation.');
    }

    const unmatchedStatementLines = rec.lines.filter((l) => !l.isMatched);
    const availableBook = [...detail.unmatchedBookLines];
    const usedBookIds = new Set<string>();
    const pairs: Array<{ statementLineId: string; journalLineId: string }> = [];

    for (const stmtLine of unmatchedStatementLines) {
      const stmtAmt = BHDDecimal.roundBHD(new Decimal(stmtLine.amount.toString()));
      const stmtTime = stmtLine.transactionDate.getTime();
      const stmtRef = (stmtLine.reference || '').trim().toLowerCase();

      let bestCandidate: (typeof availableBook)[number] | null = null;
      let bestScore = -1;

      for (const bookLine of availableBook) {
        if (usedBookIds.has(bookLine.id)) continue;
        const bookAmt = BHDDecimal.roundBHD(bookLine.signedAmount);
        if (!bookAmt.eq(stmtAmt)) continue;

        const diffDays = Math.abs(bookLine.transactionDate.getTime() - stmtTime) / 86_400_000;
        if (diffDays > 7) continue;

        let score = 100 - diffDays * 10;
        const entryNum = bookLine.entryNumber.toLowerCase();
        const bookDesc = bookLine.description.toLowerCase();
        if (stmtRef && (entryNum.includes(stmtRef) || bookDesc.includes(stmtRef))) {
          score += 50;
        }
        if (score > bestScore) {
          bestScore = score;
          bestCandidate = bookLine;
        }
      }

      if (bestCandidate) {
        usedBookIds.add(bestCandidate.id);
        pairs.push({ statementLineId: stmtLine.id, journalLineId: bestCandidate.id });
      }
    }

    if (pairs.length > 0) {
      const now = new Date();
      await rawPrisma.$transaction(async (tx) => {
        for (const pair of pairs) {
          await tx.bankReconciliationLine.update({
            where: { id: pair.statementLineId },
            data: {
              journalLineId: pair.journalLineId,
              isMatched: true,
              matchedAt: now,
            },
          });
        }
        await tx.auditLog.create({
          data: {
            companyId,
            userId,
            action: 'BANK_RECONCILIATION_AUTO_MATCHED',
            entityType: 'BankReconciliation',
            entityId: rec.id,
            newState: { matchedCount: pairs.length },
          },
        });
        await this.recalculateHeaderInTx(tx, companyId, rec.id);
      });
    }

    return {
      matchedCount: pairs.length,
      ...(await this.getReconciliationById(companyId, rec.id)),
    };
  }

  /**
   * Manually matches or unmatches a statement line with a specific `JournalLine` belonging to the same company & bank account.
   */
  static async matchLine(
    companyId: string,
    userId: string,
    reconciliationId: string,
    lineId: string,
    journalLineId: string | null
  ) {
    const rec = await assertTenantOwned(
      rawPrisma.bankReconciliation.findFirst({
        where: { id: reconciliationId, companyId },
        include: { bankAccount: true },
      }),
      'Bank Reconciliation',
      reconciliationId
    );
    if (rec.status !== ReconciliationStatus.IN_PROGRESS) {
      throw new ConflictError('Cannot modify matches on a COMPLETED reconciliation.');
    }

    const line = await assertTenantOwned(
      rawPrisma.bankReconciliationLine.findFirst({
        where: { id: lineId, reconciliationId: rec.id },
      }),
      'Reconciliation Statement Line',
      lineId
    );

    if (journalLineId !== null) {
      const jl = await assertTenantOwned(
        rawPrisma.journalLine.findFirst({
          where: {
            id: journalLineId,
            accountId: rec.bankAccountId,
            journalEntry: { companyId, status: { in: ['POSTED', 'REVERSED'] } },
          },
          include: { journalEntry: { select: { entryNumber: true } } },
        }),
        'Bank Journal Line',
        journalLineId
      );

      // Ensure 1-to-1 match exclusivity across this session and all completed reconciliations
      const duplicate = await rawPrisma.bankReconciliationLine.findFirst({
        where: {
          journalLineId,
          id: { not: line.id },
          reconciliation: {
            companyId,
            OR: [{ id: rec.id }, { status: ReconciliationStatus.COMPLETED }],
          },
        },
      });
      if (duplicate) {
        throw new ConflictError('This GL transaction is already matched to another statement row.');
      }

      const debit = new Decimal(jl.debit.toString());
      const credit = new Decimal(jl.credit.toString());
      const signedBook =
        rec.bankAccount.normalBalance === 'DEBIT'
          ? BHDDecimal.roundBHD(debit.sub(credit))
          : BHDDecimal.roundBHD(credit.sub(debit));
      const stmtAmount = BHDDecimal.roundBHD(new Decimal(line.amount.toString()));

      if (!signedBook.eq(stmtAmount)) {
        throw new BadRequestError(
          `Amount Mismatch: Statement line is BHD ${stmtAmount.toFixed(3)} while GL entry ${jl.journalEntry.entryNumber} is BHD ${signedBook.toFixed(3)}.`
        );
      }
    }

    await rawPrisma.$transaction(async (tx) => {
      await tx.bankReconciliationLine.update({
        where: { id: line.id },
        data: {
          journalLineId,
          isMatched: journalLineId !== null,
          matchedAt: journalLineId !== null ? new Date() : null,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: journalLineId ? 'BANK_LINE_MATCHED' : 'BANK_LINE_UNMATCHED',
          entityType: 'BankReconciliationLine',
          entityId: line.id,
          newState: { journalLineId },
        },
      });

      await this.recalculateHeaderInTx(tx, companyId, rec.id);
    });

    return this.getReconciliationById(companyId, rec.id);
  }

  /**
   * Validates zero discrepancy (`difference == 0.000` & no unmatched statement rows) and locks the reconciliation.
   */
  static async completeReconciliation(
    companyId: string,
    userId: string,
    reconciliationId: string,
    notes?: string
  ) {
    const completed = await rawPrisma.$transaction(async (tx) => {
      await this.recalculateHeaderInTx(tx, companyId, reconciliationId);

      const rec = await tx.bankReconciliation.findFirst({
        where: { id: reconciliationId, companyId },
        include: {
          bankAccount: true,
          lines: true,
        },
      });
      if (!rec) {
        throw new NotFoundError('Bank Reconciliation', reconciliationId);
      }
      if (rec.status === ReconciliationStatus.COMPLETED) {
        throw new ConflictError(`${rec.reconciliationNumber} is already completed and locked.`);
      }

      const unmatchedStmt = rec.lines.filter((l) => !l.isMatched);
      if (unmatchedStmt.length > 0) {
        throw new BadRequestError(
          `Unmatched Lines: ${unmatchedStmt.length} statement row(s) are still unmatched. Match all statement rows to Bank GL entries before completing.`
        );
      }

      const diff = BHDDecimal.roundBHD(new Decimal(rec.difference.toString()));
      if (!diff.isZero()) {
        throw new BadRequestError(
          `Out of Balance: Statement balance (${BHDDecimal.format(rec.statementBalance.toString())}) differs from ${rec.bankAccount.code} ${rec.bankAccount.name} ledger (${BHDDecimal.format(rec.ledgerBalance.toString())}) by BHD ${diff.toFixed(3)}.`
        );
      }

      const updated = await tx.bankReconciliation.update({
        where: { id: rec.id },
        data: {
          status: ReconciliationStatus.COMPLETED,
          completedAt: new Date(),
          completedById: userId,
          notes: notes !== undefined ? notes.trim() || null : rec.notes,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'BANK_RECONCILIATION_COMPLETED',
          entityType: 'BankReconciliation',
          entityId: rec.id,
          newState: {
            reconciliationNumber: rec.reconciliationNumber,
            statementBalance: Number(rec.statementBalance),
            ledgerBalance: Number(rec.ledgerBalance),
            matchedLines: rec.lines.length,
          },
        },
      });

      return updated;
    });

    return this.getReconciliationById(companyId, completed.id);
  }

  /**
   * Deletes an `IN_PROGRESS` draft reconciliation; `COMPLETED` audit snapshots cannot be deleted.
   */
  static async deleteReconciliation(companyId: string, userId: string, reconciliationId: string) {
    const rec = await assertTenantOwned(
      rawPrisma.bankReconciliation.findFirst({
        where: { id: reconciliationId, companyId },
      }),
      'Bank Reconciliation',
      reconciliationId
    );
    if (rec.status === ReconciliationStatus.COMPLETED) {
      throw new ConflictError('Completed bank reconciliations are locked for audit compliance and cannot be deleted.');
    }

    await rawPrisma.$transaction(async (tx) => {
      await tx.bankReconciliation.delete({ where: { id: rec.id } });
      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'BANK_RECONCILIATION_DELETED',
          entityType: 'BankReconciliation',
          entityId: rec.id,
          previousState: { reconciliationNumber: rec.reconciliationNumber },
        },
      });
    });

    return { deleted: true, id: rec.id };
  }
}
