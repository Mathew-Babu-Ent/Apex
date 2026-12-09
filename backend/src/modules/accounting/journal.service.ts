import Decimal from 'decimal.js';
import { Prisma, PrismaClient } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError, UnbalancedLedgerError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { JournalLineDraft } from '../transactions/transaction.types.js';
import { PartiesService } from '../parties/parties.service.js';

export interface ManualJournalOperationalLink {
  kind: 'EXPENSE' | 'PURCHASE_BILL' | 'INVOICE';
  categoryId?: string | null;
  supplierId?: string | null;
  customerId?: string | null;
  partyId?: string | null;
  dueDate?: string | null;
}

export interface PostManualJournalWithLinkInput {
  companyId: string;
  userId: string;
  description: string;
  transactionDate?: Date;
  lines: JournalLineDraft[];
  linkOperational?: ManualJournalOperationalLink;
}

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
        const maybeGroup = await tx.accountGroup.findFirst({
          where: { companyId: input.companyId, OR: [{ id: code }, { code }] },
        });
        if (maybeGroup) {
          throw new BadRequestError(
            `'${maybeGroup.name}' is an Account Group classification node and cannot receive direct journal postings.`
          );
        }
        throw new NotFoundError(`Ledger Account with code '${code}' in this company`);
      }
    }

    // 3b. Resolve and validate optional Party & PartyLedger attribution on journal lines
    const requestedPartyIds = Array.from(
      new Set(input.lines.map((l) => l.partyId).filter((id): id is string => Boolean(id)))
    );
    const validParties = requestedPartyIds.length
      ? await tx.party.findMany({
          where: { id: { in: requestedPartyIds }, companyId: input.companyId },
          include: { ledgers: true },
        })
      : [];
    const partyById = new Map(validParties.map((p) => [p.id, p]));
    for (const pid of requestedPartyIds) {
      if (!partyById.has(pid)) {
        throw new NotFoundError('Party', pid);
      }
    }

    const requestedLedgerIds = Array.from(
      new Set(input.lines.map((l) => l.partyLedgerId).filter((id): id is string => Boolean(id)))
    );
    const validLedgers = requestedLedgerIds.length
      ? await tx.partyLedger.findMany({
          where: { id: { in: requestedLedgerIds }, companyId: input.companyId },
        })
      : [];
    const ledgerById = new Map(validLedgers.map((l) => [l.id, l]));
    for (const lid of requestedLedgerIds) {
      if (!ledgerById.has(lid)) {
        throw new NotFoundError('PartyLedger', lid);
      }
    }

    const resolveLineAttribution = (l: JournalLineDraft) => {
      let partyId = l.partyId || null;
      let partyLedgerId = l.partyLedgerId || null;
      if (partyLedgerId && !partyId) {
        partyId = ledgerById.get(partyLedgerId)?.partyId ?? null;
      }
      if (partyId && !partyLedgerId) {
        const party = partyById.get(partyId);
        if (party) {
          if (l.accountCode === '1200') {
            partyLedgerId = party.ledgers.find((pl) => pl.ledgerType === 'CUSTOMER')?.id ?? null;
          } else if (l.accountCode === '2010') {
            partyLedgerId = party.ledgers.find((pl) => pl.ledgerType === 'SUPPLIER')?.id ?? null;
          }
        }
      }
      if (input.referenceType === 'MANUAL' && (l.accountCode === '1200' || l.accountCode === '2010') && !partyLedgerId) {
        throw new BadRequestError(
          `Manual journal entries affecting control account ${l.accountCode} must specify a valid Party with the matching Customer/Supplier sub-ledger.`
        );
      }
      return { partyId, partyLedgerId };
    };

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
          create: input.lines.map((l) => {
            const attr = resolveLineAttribution(l);
            return {
              accountId: accountMap.get(l.accountCode)!,
              partyId: attr.partyId,
              partyLedgerId: attr.partyLedgerId,
              debit: BHDDecimal.roundBHD(l.debit).toNumber(),
              credit: BHDDecimal.roundBHD(l.credit).toNumber(),
              description: l.description,
            };
          }),
        },
      },
      include: {
        lines: {
          include: {
            account: true,
            party: { select: { id: true, name: true, partyType: true } },
            partyLedger: { select: { id: true, code: true, name: true, ledgerType: true } },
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
    return rawPrisma.$transaction((tx) =>
      JournalService.reverseEntryInTx(tx, companyId, userId, entryId, reason)
    );
  }

  /**
   * Transaction-scoped compensating journal reversal for atomic integration with Voucher voids.
   */
  static async reverseEntryInTx(
    tx: Prisma.TransactionClient,
    companyId: string,
    userId: string,
    entryId: string,
    reason: string
  ) {
    const original = await tx.journalEntry.findFirst({
      where: { id: entryId, companyId },
      include: {
        lines: {
          include: {
            account: true,
            party: {
              select: { id: true, name: true, partyType: true },
            },
            partyLedger: {
              select: { id: true, name: true, code: true, ledgerType: true },
            },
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

    const reversingLines: JournalLineDraft[] = original.lines.map((line) => ({
      accountCode: line.account.code,
      debit: new Decimal(line.credit.toString()),
      credit: new Decimal(line.debit.toString()),
      description: `Reversal of ${original.entryNumber}: ${line.description || original.description}`,
      partyId: line.partyId ?? undefined,
      partyLedgerId: line.partyLedgerId ?? undefined,
    }));

    const reversalEntry = await JournalService.postEntry(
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

    await tx.journalEntry.update({
      where: { id: original.id },
      data: {
        status: 'REVERSED',
        reversedById: userId,
        reversalPairId: reversalEntry.id,
      },
    });

    await tx.journalEntry.update({
      where: { id: reversalEntry.id },
      data: {
        reversalPairId: original.id,
      },
    });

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
              party: {
                select: { id: true, name: true, partyType: true },
              },
              partyLedger: {
                select: { id: true, name: true, code: true, ledgerType: true },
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
            party: {
              select: { id: true, name: true, partyType: true },
            },
            partyLedger: {
              select: { id: true, name: true, code: true, ledgerType: true },
            },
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

      // 6. Resolve party attribution & replace lines
      const reqPartyIds = Array.from(
        new Set(input.lines.map((l) => l.partyId).filter((id): id is string => Boolean(id)))
      );
      const parties = reqPartyIds.length
        ? await tx.party.findMany({
            where: { id: { in: reqPartyIds }, companyId: input.companyId },
            include: { ledgers: true },
          })
        : [];
      const partyById = new Map(parties.map((p) => [p.id, p]));
      for (const pid of reqPartyIds) {
        if (!partyById.has(pid)) throw new NotFoundError('Party', pid);
      }

      await tx.journalLine.deleteMany({
        where: { journalEntryId: original.id },
      });

      const updated = await tx.journalEntry.update({
        where: { id: original.id },
        data: {
          description: input.description ?? original.description,
          transactionDate: input.transactionDate ?? original.transactionDate,
          lines: {
            create: input.lines.map((l) => {
              let partyId = l.partyId || null;
              let partyLedgerId = l.partyLedgerId || null;
              if (partyId && !partyLedgerId) {
                const p = partyById.get(partyId);
                if (l.accountCode === '1200') {
                  partyLedgerId = p?.ledgers.find((pl) => pl.ledgerType === 'CUSTOMER')?.id ?? null;
                } else if (l.accountCode === '2010') {
                  partyLedgerId = p?.ledgers.find((pl) => pl.ledgerType === 'SUPPLIER')?.id ?? null;
                }
              }
              if (original.referenceType === 'MANUAL' && (l.accountCode === '1200' || l.accountCode === '2010') && !partyLedgerId) {
                throw new BadRequestError(
                  `Manual journal entries affecting control account ${l.accountCode} must specify a valid Party with the matching Customer/Supplier sub-ledger.`
                );
              }
              return {
                accountId: accountMap.get(l.accountCode)!,
                partyId,
                partyLedgerId,
                debit: BHDDecimal.roundBHD(l.debit).toNumber(),
                credit: BHDDecimal.roundBHD(l.credit).toNumber(),
                description: l.description,
              };
            }),
          },
        },
        include: {
          lines: {
            include: {
              account: true,
              party: { select: { id: true, name: true, partyType: true } },
              partyLedger: { select: { id: true, code: true, name: true, ledgerType: true } },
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
          party: {
            select: { id: true, name: true, partyType: true },
          },
          partyLedger: {
            select: { id: true, name: true, code: true, ledgerType: true },
          },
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

  /**
   * Atomically posts a manual journal entry and optionally creates a linked
   * operational Expense, non-stock PurchaseBill, or service Invoice without
   * double-posting to the General Ledger.
   */
  static async postManualEntry(input: PostManualJournalWithLinkInput) {
    return rawPrisma.$transaction(async (tx) => {
      const txDate = input.transactionDate ?? new Date();
      const entry = await JournalService.postEntry(
        {
          companyId: input.companyId,
          userId: input.userId,
          description: input.description,
          referenceType: 'MANUAL',
          transactionDate: txDate,
          lines: input.lines,
        },
        tx
      );

      if (!input.linkOperational) {
        return { entry, linkedRecord: null };
      }

      const link = input.linkOperational;
      const dueDate = link.dueDate ? new Date(link.dueDate) : new Date(txDate.getTime() + 30 * 86_400_000);
      const totalDebit = input.lines.reduce((s, l) => s.add(BHDDecimal.roundBHD(l.debit)), new Decimal(0));
      const totalCredit = input.lines.reduce((s, l) => s.add(BHDDecimal.roundBHD(l.credit)), new Decimal(0));
      const inputVatDebit = input.lines
        .filter((l) => l.accountCode === '2110')
        .reduce((s, l) => s.add(BHDDecimal.roundBHD(l.debit)), new Decimal(0));
      const outputVatCredit = input.lines
        .filter((l) => l.accountCode === '2100')
        .reduce((s, l) => s.add(BHDDecimal.roundBHD(l.credit)), new Decimal(0));

      // Derive payment/funding status from credit lines (or debit lines for Invoice)
      const creditCodes = new Set(input.lines.filter((l) => Number(l.credit) > 0).map((l) => l.accountCode));
      const debitCodes = new Set(input.lines.filter((l) => Number(l.debit) > 0).map((l) => l.accountCode));

      if (link.kind === 'EXPENSE') {
        let categoryId = link.categoryId ?? null;
        if (categoryId) {
          const cat = await tx.expenseCategory.findFirst({ where: { id: categoryId, companyId: input.companyId } });
          if (!cat) throw new NotFoundError('ExpenseCategory', categoryId);
        } else {
          const firstCat = await tx.expenseCategory.findFirst({
            where: { companyId: input.companyId },
            orderBy: { name: 'asc' },
          });
          if (!firstCat) throw new BadRequestError('No active Expense Category found to link this expense.');
          categoryId = firstCat.id;
        }

        const taxAmount = BHDDecimal.roundBHD(inputVatDebit);
        const netAmount = BHDDecimal.roundBHD(totalDebit.sub(taxAmount));
        const total = BHDDecimal.roundBHD(totalDebit);
        if (netAmount.lte(0)) {
          throw new BadRequestError('Expense net amount derived from debits must be greater than zero.');
        }

        const partyIdFromLine = input.lines.find((l) => l.partyId)?.partyId ?? null;
        const resolvedPartyId = link.partyId ?? partyIdFromLine;
        if (resolvedPartyId) {
          const party = await tx.party.findFirst({ where: { id: resolvedPartyId, companyId: input.companyId } });
          if (!party) throw new NotFoundError('Party', resolvedPartyId);
        }

        const isCash = creditCodes.has('1010');
        const isBank = creditCodes.has('1020');
        const isEmp = creditCodes.has('2030');
        const isSh = creditCodes.has('2040');
        const isCap = creditCodes.has('3010');
        const isSettled = isCash || isBank || isEmp || isSh || isCap;

        const fundingSource = isCash
          ? 'CASH'
          : isBank
            ? 'BANK'
            : isEmp
              ? 'EMPLOYEE_REIMBURSABLE'
              : isSh
                ? 'SHAREHOLDER_LOAN'
                : isCap
                  ? 'OWNER_CAPITAL'
                  : 'CREDIT';
        const paymentMethod = isCash ? 'PETTY_CASH' : fundingSource;

        const expense = await tx.expense.create({
          data: {
            companyId: input.companyId,
            categoryId,
            partyId: resolvedPartyId,
            journalEntryId: entry.id,
            amount: netAmount.toNumber(),
            taxAmount: taxAmount.toNumber(),
            total: total.toNumber(),
            paidAmount: isSettled ? total.toNumber() : 0,
            balanceDue: isSettled ? 0 : total.toNumber(),
            status: isSettled ? 'PAID' : 'PENDING',
            paymentMethod,
            fundingSource: fundingSource as any,
            reimbursementStatus: isEmp || isSh ? 'PENDING' : null,
            expenseDate: txDate,
            dueDate: isSettled ? null : dueDate,
            description: input.description,
          },
        });
        return { entry, linkedRecord: { kind: 'EXPENSE', id: expense.id } };
      }

      if (link.kind === 'PURCHASE_BILL') {
        let supplierId = link.supplierId ?? null;
        let partyId = link.partyId ?? input.lines.find((l) => l.accountCode === '2010' && l.partyId)?.partyId ?? null;

        if (supplierId) {
          const sup = await tx.supplier.findFirst({ where: { id: supplierId, companyId: input.companyId } });
          if (!sup) throw new NotFoundError('Supplier', supplierId);
          const pCtx = await PartiesService.ensurePartyForSupplierIdInTx(tx, input.companyId, supplierId);
          partyId = pCtx.partyId;
        } else if (partyId) {
          const party = await tx.party.findFirst({ where: { id: partyId, companyId: input.companyId } });
          if (!party) throw new NotFoundError('Party', partyId);
          let sup = await tx.supplier.findFirst({ where: { companyId: input.companyId, partyId } });
          if (!sup) {
            sup = await tx.supplier.create({
              data: { companyId: input.companyId, partyId, name: party.name, phone: party.phone, email: party.email },
            });
          }
          await PartiesService.ensurePartyForSupplierIdInTx(tx, input.companyId, sup.id);
          supplierId = sup.id;
        } else {
          throw new BadRequestError('A Supplier or Party is required to create a linked Purchase Bill.');
        }

        const taxAmount = BHDDecimal.roundBHD(inputVatDebit);
        const subtotal = BHDDecimal.roundBHD(totalDebit.sub(taxAmount));
        const totalAmount = BHDDecimal.roundBHD(totalDebit);
        if (subtotal.lte(0)) {
          throw new BadRequestError('Purchase Bill subtotal derived from debits must be greater than zero.');
        }

        const year = txDate.getFullYear();
        const seq = await tx.documentSequence.upsert({
          where: { companyId_docType_year: { companyId: input.companyId, docType: 'PURCHASE_BILL', year } },
          update: { currentValue: { increment: 1 } },
          create: { companyId: input.companyId, docType: 'PURCHASE_BILL', year, currentValue: 1 },
        });
        const billNumber = `BILL-${year}-${seq.currentValue.toString().padStart(4, '0')}`;

        const isCash = creditCodes.has('1010');
        const isBank = creditCodes.has('1020');
        const isEmp = creditCodes.has('2030');
        const isSh = creditCodes.has('2040');
        const isCap = creditCodes.has('3010');
        const isSettled = isCash || isBank || isEmp || isSh || isCap;
        const fundingSource = isCash
          ? 'CASH'
          : isBank
            ? 'BANK'
            : isEmp
              ? 'EMPLOYEE_REIMBURSABLE'
              : isSh
                ? 'SHAREHOLDER_LOAN'
                : isCap
                  ? 'OWNER_CAPITAL'
                  : 'CREDIT';
        const paymentSource = isCash ? 'CASH' : isSettled ? 'BANK' : 'CREDIT';
        const taxRate = taxAmount.gt(0) ? Number(taxAmount.div(subtotal).toFixed(4)) : 0;

        const bill = await tx.purchaseBill.create({
          data: {
            companyId: input.companyId,
            billNumber,
            supplierId,
            partyId,
            billDate: txDate,
            dueDate,
            subtotal: subtotal.toNumber(),
            taxAmount: taxAmount.toNumber(),
            totalAmount: totalAmount.toNumber(),
            paidAmount: isSettled ? totalAmount.toNumber() : 0,
            status: isSettled ? 'PAID' : 'PENDING',
            paymentSource: paymentSource as any,
            fundingSource: fundingSource as any,
            reimbursementStatus: isEmp || isSh ? 'PENDING' : null,
            journalEntryId: entry.id,
            createdById: input.userId,
            notes: `Linked to Manual Journal ${entry.entryNumber}`,
            items: {
              create: [
                {
                  description: input.description,
                  quantity: 1,
                  unitCost: subtotal.toNumber(),
                  taxRate,
                  taxAmount: taxAmount.toNumber(),
                  lineTotal: totalAmount.toNumber(),
                },
              ],
            },
          },
        });
        return { entry, linkedRecord: { kind: 'PURCHASE_BILL', id: bill.id, number: bill.billNumber } };
      }

      // INVOICE
      let customerId = link.customerId ?? null;
      const partyId = link.partyId ?? input.lines.find((l) => l.accountCode === '1200' && l.partyId)?.partyId ?? null;
      if (customerId) {
        const cust = await tx.customer.findFirst({ where: { id: customerId, companyId: input.companyId } });
        if (!cust) throw new NotFoundError('Customer', customerId);
      } else if (partyId) {
        const party = await tx.party.findFirst({ where: { id: partyId, companyId: input.companyId } });
        if (!party) throw new NotFoundError('Party', partyId);
        let cust = await tx.customer.findFirst({ where: { companyId: input.companyId, partyId } });
        if (!cust) {
          cust = await tx.customer.create({
            data: { companyId: input.companyId, partyId, name: party.name, phone: party.phone, email: party.email },
          });
        }
        await PartiesService.ensurePartyForCustomerIdInTx(tx, input.companyId, cust.id);
        customerId = cust.id;
      } else {
        const walkIn = await PartiesService.ensureWalkInCustomerInTx(tx, input.companyId);
        customerId = walkIn.customerId;
      }

      const taxTotal = BHDDecimal.roundBHD(outputVatCredit);
      const subtotal = BHDDecimal.roundBHD(totalCredit.sub(taxTotal));
      const total = BHDDecimal.roundBHD(totalCredit);
      if (subtotal.lte(0)) {
        throw new BadRequestError('Invoice subtotal derived from credits must be greater than zero.');
      }

      const year = txDate.getFullYear();
      const seq = await tx.documentSequence.upsert({
        where: { companyId_docType_year: { companyId: input.companyId, docType: 'INVOICE', year } },
        update: { currentValue: { increment: 1 } },
        create: { companyId: input.companyId, docType: 'INVOICE', year, currentValue: 1 },
      });
      const invoiceNumber = `INV-${year}-${seq.currentValue.toString().padStart(4, '0')}`;
      const isImmediateCashOrBank = (debitCodes.has('1010') || debitCodes.has('1020')) && !debitCodes.has('1200');
      const taxRate = taxTotal.gt(0) ? Number(taxTotal.div(subtotal).toFixed(4)) : 0;

      const invoice = await tx.invoice.create({
        data: {
          companyId: input.companyId,
          customerId,
          invoiceNumber,
          invoiceType: 'SALES',
          issueDate: txDate,
          dueDate,
          subtotal: subtotal.toNumber(),
          taxTotal: taxTotal.toNumber(),
          total: total.toNumber(),
          amountPaid: isImmediateCashOrBank ? total.toNumber() : 0,
          status: isImmediateCashOrBank ? 'PAID' : 'ISSUED',
          notes: `Linked to Manual Journal ${entry.entryNumber}`,
          lines: {
            create: [
              {
                description: input.description,
                quantity: 1,
                unitPrice: subtotal.toNumber(),
                taxRate,
                taxAmount: taxTotal.toNumber(),
                lineTotal: total.toNumber(),
              },
            ],
          },
        },
      });
      return { entry, linkedRecord: { kind: 'INVOICE', id: invoice.id, number: invoice.invoiceNumber } };
    });
  }
}
