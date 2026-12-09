import Decimal from 'decimal.js';
import { rawPrisma } from '../../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../../core/errors/app.error.js';
import { BHDDecimal } from '../../../core/math/decimal.util.js';
import {
  BalanceSheetQuery,
  GeneralLedgerQuery,
  ProfitAndLossQuery,
  TrialBalanceQuery,
} from './reports.schemas.js';

type AccountFilterMode = 'ALL' | 'WITH_TRANSACTIONS' | 'NON_ZERO';

interface GroupRecord {
  id: string;
  name: string;
  code: string | null;
  parentGroupId: string | null;
  rootType: string;
  normalBalance: string;
  reportType: string;
  sortOrder: number;
}

interface HierarchyAccountLeaf {
  id: string;
  code: string;
  name: string;
  category: string;
  normalBalance: string;
  groupId: string | null;
  hasTransactions: boolean;
  amount?: number;
  compareAmount?: number;
  difference?: number;
  changePct?: number | null;
  debitBalance?: number;
  creditBalance?: number;
  compareDebitBalance?: number;
  compareCreditBalance?: number;
  openingDebit?: number;
  openingCredit?: number;
  periodDebit?: number;
  periodCredit?: number;
  closingDebit?: number;
  closingCredit?: number;
  totalDebit?: number;
  totalCredit?: number;
}

interface HierarchyGroupNode {
  id: string;
  name: string;
  code: string | null;
  rootType: string;
  parentGroupId: string | null;
  sortOrder: number;
  amount: number;
  compareAmount?: number;
  difference?: number;
  changePct?: number | null;
  debitBalance: number;
  creditBalance: number;
  openingDebit?: number;
  openingCredit?: number;
  periodDebit?: number;
  periodCredit?: number;
  closingDebit?: number;
  closingCredit?: number;
  accounts: HierarchyAccountLeaf[];
  children: HierarchyGroupNode[];
}

const CASH_BANK_CODES = new Set(['1010', '1020', '1030']);
const CONTROL_AR_AP_CODES = new Set(['1200', '2010']);

export class ReportsService {
  private static validateRange(startDate?: string, endDate?: string, label = 'period') {
    if (startDate && endDate && startDate > endDate) {
      throw new BadRequestError(`Start date cannot be after end date for ${label}.`);
    }
  }

  /**
   * Resolves the start of the active financial year containing `cutOff`
   * using the company's configured `fiscalYearStartMonth` and `fiscalYearStartDay`.
   */
  static resolveFiscalYearStart(cutOff: Date, fyMonth = 1, fyDay = 1): Date {
    const safeMonth = Math.min(Math.max(fyMonth || 1, 1), 12);
    const year = cutOff.getUTCFullYear();
    const maxDays = new Date(Date.UTC(year, safeMonth, 0)).getUTCDate();
    const safeDay = Math.min(Math.max(fyDay || 1, 1), maxDays);

    let candidate = new Date(Date.UTC(year, safeMonth - 1, safeDay, 0, 0, 0, 0));
    if (candidate.getTime() > cutOff.getTime()) {
      const prevYear = year - 1;
      const prevMaxDays = new Date(Date.UTC(prevYear, safeMonth, 0)).getUTCDate();
      const prevDay = Math.min(Math.max(fyDay || 1, 1), prevMaxDays);
      candidate = new Date(Date.UTC(prevYear, safeMonth - 1, prevDay, 0, 0, 0, 0));
    }
    return candidate;
  }

  /**
   * Expands selected parent `AccountGroup` IDs recursively to include all child groups,
   * and returns the allowed account ID set when group/account filters are specified.
   */
  private static resolveAllowedAccountIds(
    accounts: Array<{ id: string; groupId: string | null }>,
    groups: GroupRecord[],
    groupIds?: string[],
    accountIds?: string[]
  ): Set<string> | null {
    let allowedByGroup: Set<string> | null = null;
    if (groupIds && groupIds.length > 0) {
      const childrenByParent = new Map<string, string[]>();
      for (const g of groups) {
        if (g.parentGroupId) {
          const list = childrenByParent.get(g.parentGroupId) ?? [];
          list.push(g.id);
          childrenByParent.set(g.parentGroupId, list);
        }
      }

      const expandedGroupIds = new Set<string>(groupIds);
      const queue = [...groupIds];
      while (queue.length > 0) {
        const curr = queue.shift()!;
        for (const childId of childrenByParent.get(curr) ?? []) {
          if (!expandedGroupIds.has(childId)) {
            expandedGroupIds.add(childId);
            queue.push(childId);
          }
        }
      }

      allowedByGroup = new Set(
        accounts.filter((a) => a.groupId && expandedGroupIds.has(a.groupId)).map((a) => a.id)
      );
    }

    const allowedByAccount = accountIds && accountIds.length > 0 ? new Set(accountIds) : null;
    if (!allowedByGroup && !allowedByAccount) return null;
    if (allowedByGroup && allowedByAccount) {
      return new Set([...allowedByGroup].filter((id) => allowedByAccount.has(id)));
    }
    return allowedByGroup ?? allowedByAccount;
  }

  private static matchesAccountFilter(
    filter: AccountFilterMode,
    hasTransactions: boolean,
    ...balances: Array<number | undefined>
  ): boolean {
    if (filter === 'ALL') return true;
    if (filter === 'WITH_TRANSACTIONS') return hasTransactions;
    return balances.some((b) => b !== undefined && Math.abs(b) > 0.0001);
  }

  private static computePctChange(current: number, previous: number): number | null {
    if (Math.abs(previous) < 0.0001) {
      return null;
    }
    return new Decimal(current)
      .sub(previous)
      .div(new Decimal(previous).abs())
      .mul(100)
      .toDecimalPlaces(2)
      .toNumber();
  }

  /**
   * Builds a nested `AccountGroup` hierarchy for the given rootTypes (`INCOME`, `EXPENSE`, etc.).
   * Sums leaf account metrics recursively up to parent groups and prunes empty branches when filtering.
   */
  private static buildHierarchySections(
    groups: GroupRecord[],
    rootTypes: string[],
    leaves: HierarchyAccountLeaf[],
    options: {
      includeComparison?: boolean;
      includeRangeColumns?: boolean;
      pruneEmptyGroups?: boolean;
    } = {}
  ): HierarchyGroupNode[] {
    const allowedRoots = new Set(rootTypes);
    const relevantGroups = groups
      .filter((g) => allowedRoots.has(g.rootType))
      .sort((a, b) => a.sortOrder - b.sortOrder || a.name.localeCompare(b.name));

    const leavesByGroup = new Map<string, HierarchyAccountLeaf[]>();
    const ungroupedLeaves: HierarchyAccountLeaf[] = [];
    const groupIdsSet = new Set(relevantGroups.map((g) => g.id));

    for (const leaf of leaves) {
      if (leaf.groupId && groupIdsSet.has(leaf.groupId)) {
        const list = leavesByGroup.get(leaf.groupId) ?? [];
        list.push(leaf);
        leavesByGroup.set(leaf.groupId, list);
      } else {
        ungroupedLeaves.push(leaf);
      }
    }

    const childrenByParent = new Map<string | null, GroupRecord[]>();
    for (const g of relevantGroups) {
      const parentKey = g.parentGroupId && groupIdsSet.has(g.parentGroupId) ? g.parentGroupId : null;
      const list = childrenByParent.get(parentKey) ?? [];
      list.push(g);
      childrenByParent.set(parentKey, list);
    }

    const buildNode = (g: GroupRecord): HierarchyGroupNode | null => {
      const childNodes = (childrenByParent.get(g.id) ?? [])
        .map(buildNode)
        .filter((n): n is HierarchyGroupNode => n !== null);
      const directAccounts = (leavesByGroup.get(g.id) ?? []).sort((a, b) =>
        a.code.localeCompare(b.code)
      );

      if (options.pruneEmptyGroups && childNodes.length === 0 && directAccounts.length === 0) {
        return null;
      }

      const sumField = (getter: (a: HierarchyAccountLeaf) => number | undefined, childGetter: (c: HierarchyGroupNode) => number | undefined) => {
        let total = new Decimal(0);
        for (const a of directAccounts) total = total.add(getter(a) ?? 0);
        for (const c of childNodes) total = total.add(childGetter(c) ?? 0);
        return BHDDecimal.roundBHD(total).toNumber();
      };

      const amount = sumField((a) => a.amount, (c) => c.amount);
      const compareAmount = options.includeComparison
        ? sumField((a) => a.compareAmount, (c) => c.compareAmount)
        : undefined;
      const difference = options.includeComparison
        ? BHDDecimal.roundBHD(new Decimal(amount).sub(compareAmount ?? 0)).toNumber()
        : undefined;
      const changePct = options.includeComparison
        ? this.computePctChange(amount, compareAmount ?? 0)
        : undefined;

      return {
        id: g.id,
        name: g.name,
        code: g.code,
        rootType: g.rootType,
        parentGroupId: g.parentGroupId,
        sortOrder: g.sortOrder,
        amount,
        ...(options.includeComparison ? { compareAmount, difference, changePct } : {}),
        debitBalance: sumField((a) => a.debitBalance, (c) => c.debitBalance),
        creditBalance: sumField((a) => a.creditBalance, (c) => c.creditBalance),
        ...(options.includeRangeColumns
          ? {
              openingDebit: sumField((a) => a.openingDebit, (c) => c.openingDebit),
              openingCredit: sumField((a) => a.openingCredit, (c) => c.openingCredit),
              periodDebit: sumField((a) => a.periodDebit, (c) => c.periodDebit),
              periodCredit: sumField((a) => a.periodCredit, (c) => c.periodCredit),
              closingDebit: sumField((a) => a.closingDebit, (c) => c.closingDebit),
              closingCredit: sumField((a) => a.closingCredit, (c) => c.closingCredit),
            }
          : {}),
        accounts: directAccounts,
        children: childNodes,
      };
    };

    const roots = (childrenByParent.get(null) ?? [])
      .map(buildNode)
      .filter((n): n is HierarchyGroupNode => n !== null);

    if (ungroupedLeaves.length > 0) {
      const sumLeaves = (getter: (a: HierarchyAccountLeaf) => number | undefined) => {
        let total = new Decimal(0);
        for (const a of ungroupedLeaves) total = total.add(getter(a) ?? 0);
        return BHDDecimal.roundBHD(total).toNumber();
      };
      const amount = sumLeaves((a) => a.amount);
      const compareAmount = options.includeComparison ? sumLeaves((a) => a.compareAmount) : undefined;
      roots.push({
        id: 'ungrouped',
        name: 'Ungrouped Accounts',
        code: null,
        rootType: rootTypes[0] ?? 'OTHER',
        parentGroupId: null,
        sortOrder: 9999,
        amount,
        ...(options.includeComparison
          ? {
              compareAmount,
              difference: BHDDecimal.roundBHD(new Decimal(amount).sub(compareAmount ?? 0)).toNumber(),
              changePct: this.computePctChange(amount, compareAmount ?? 0),
            }
          : {}),
        debitBalance: sumLeaves((a) => a.debitBalance),
        creditBalance: sumLeaves((a) => a.creditBalance),
        ...(options.includeRangeColumns
          ? {
              openingDebit: sumLeaves((a) => a.openingDebit),
              openingCredit: sumLeaves((a) => a.openingCredit),
              periodDebit: sumLeaves((a) => a.periodDebit),
              periodCredit: sumLeaves((a) => a.periodCredit),
              closingDebit: sumLeaves((a) => a.closingDebit),
              closingCredit: sumLeaves((a) => a.closingCredit),
            }
          : {}),
        accounts: ungroupedLeaves.sort((a, b) => a.code.localeCompare(b.code)),
        children: [],
      });
    }

    return roots;
  }

  /**
   * Computes GL control account reconciliation against subsidiary PartyLedgers (`1200` AR & `2010` AP)
   * without double-counting PartyLedgers in GL report totals.
   */
  private static async computeSubledgerReconciliation(
    companyId: string,
    cutOff: Date,
    glArBalance: Decimal,
    glApBalance: Decimal
  ) {
    const partyLedgers = await rawPrisma.partyLedger.findMany({
      where: { companyId },
      select: {
        id: true,
        ledgerType: true,
        journalLines: {
          where: {
            journalEntry: {
              companyId,
              status: { in: ['POSTED', 'REVERSED'] },
              transactionDate: { lte: cutOff },
            },
          },
          select: { debit: true, credit: true },
        },
      },
    });

    let arSubTotal = new Decimal(0);
    let apSubTotal = new Decimal(0);
    let arCount = 0;
    let apCount = 0;

    for (const pl of partyLedgers) {
      let debit = new Decimal(0);
      let credit = new Decimal(0);
      for (const l of pl.journalLines) {
        debit = debit.add(new Decimal(l.debit.toString()));
        credit = credit.add(new Decimal(l.credit.toString()));
      }
      if (pl.ledgerType === 'CUSTOMER') {
        arCount++;
        arSubTotal = arSubTotal.add(debit.sub(credit));
      } else {
        apCount++;
        apSubTotal = apSubTotal.add(credit.sub(debit));
      }
    }

    const arRounded = BHDDecimal.roundBHD(arSubTotal);
    const apRounded = BHDDecimal.roundBHD(apSubTotal);
    const arDiff = BHDDecimal.roundBHD(glArBalance.sub(arRounded));
    const apDiff = BHDDecimal.roundBHD(glApBalance.sub(apRounded));

    return {
      accountsReceivable: {
        controlCode: '1200',
        glBalance: glArBalance.toNumber(),
        subledgerTotal: arRounded.toNumber(),
        difference: arDiff.toNumber(),
        isReconciled: arDiff.abs().lte(0.001),
        partyCount: arCount,
      },
      accountsPayable: {
        controlCode: '2010',
        glBalance: glApBalance.toNumber(),
        subledgerTotal: apRounded.toNumber(),
        difference: apDiff.toNumber(),
        isReconciled: apDiff.abs().lte(0.001),
        partyCount: apCount,
      },
    };
  }

  /**
   * 1. Trial Balance Report:
   * Supports `AS_OF` (single cutoff) and `RANGE` (Opening + Period Movement + Closing) modes,
   * AccountGroup hierarchy, filtering, optional comparison, and AR/AP subledger reconciliation.
   */
  static async getTrialBalance(
    companyId: string,
    queryOrAsOf?: string | Partial<TrialBalanceQuery>
  ) {
    const query: TrialBalanceQuery =
      typeof queryOrAsOf === 'string' || queryOrAsOf === undefined
        ? {
            mode: 'AS_OF',
            asOfDate: queryOrAsOf,
            accountFilter: 'ALL',
          }
        : {
            mode: queryOrAsOf.mode ?? 'AS_OF',
            asOfDate: queryOrAsOf.asOfDate,
            startDate: queryOrAsOf.startDate,
            endDate: queryOrAsOf.endDate,
            compareAsOfDate: queryOrAsOf.compareAsOfDate,
            accountFilter: queryOrAsOf.accountFilter ?? 'ALL',
            groupIds: queryOrAsOf.groupIds,
            accountIds: queryOrAsOf.accountIds,
          };

    const company = await rawPrisma.company.findUnique({
      where: { id: companyId },
      select: { fiscalYearStartMonth: true, fiscalYearStartDay: true },
    });

    if (query.mode === 'RANGE') {
      this.validateRange(query.startDate, query.endDate, 'Trial Balance');
    }

    const now = new Date();
    const effectiveEndStr =
      query.mode === 'RANGE'
        ? query.endDate || now.toISOString().split('T')[0]
        : query.asOfDate || now.toISOString().split('T')[0];
    const endCutOff = new Date(`${effectiveEndStr}T23:59:59.999Z`);

    const defaultFyStart = this.resolveFiscalYearStart(
      endCutOff,
      company?.fiscalYearStartMonth ?? 1,
      company?.fiscalYearStartDay ?? 1
    );
    const effectiveStartStr =
      query.mode === 'RANGE'
        ? query.startDate || defaultFyStart.toISOString().split('T')[0]
        : undefined;
    const startCutOff = effectiveStartStr ? new Date(`${effectiveStartStr}T00:00:00.000Z`) : null;

    const [groups, accounts] = await Promise.all([
      rawPrisma.accountGroup.findMany({
        where: { companyId, isActive: true },
        orderBy: [{ sortOrder: 'asc' }, { name: 'asc' }],
      }),
      rawPrisma.account.findMany({
        where: { companyId },
        include: {
          journalLines: {
            where: {
              journalEntry: {
                companyId,
                status: { in: ['POSTED', 'REVERSED'] },
                transactionDate: { lte: endCutOff },
              },
            },
            include: {
              journalEntry: { select: { transactionDate: true } },
            },
          },
        },
        orderBy: [{ category: 'asc' }, { code: 'asc' }],
      }),
    ]);

    // Optional As-Of comparison snapshot
    const compareMap = new Map<string, { debit: number; credit: number }>();
    const hasCompare = query.mode === 'AS_OF' && Boolean(query.compareAsOfDate);
    if (hasCompare && query.compareAsOfDate) {
      const compareCutOff = new Date(`${query.compareAsOfDate}T23:59:59.999Z`);
      const compareLines = await rawPrisma.journalLine.findMany({
        where: {
          journalEntry: {
            companyId,
            status: { in: ['POSTED', 'REVERSED'] },
            transactionDate: { lte: compareCutOff },
          },
        },
        select: { accountId: true, debit: true, credit: true },
      });
      const rawTotals = new Map<string, { d: Decimal; c: Decimal }>();
      for (const l of compareLines) {
        const cur = rawTotals.get(l.accountId) ?? { d: new Decimal(0), c: new Decimal(0) };
        cur.d = cur.d.add(new Decimal(l.debit.toString()));
        cur.c = cur.c.add(new Decimal(l.credit.toString()));
        rawTotals.set(l.accountId, cur);
      }
      for (const acc of accounts) {
        const t = rawTotals.get(acc.id);
        const d = BHDDecimal.roundBHD(t?.d ?? 0);
        const c = BHDDecimal.roundBHD(t?.c ?? 0);
        const net = d.sub(c);
        compareMap.set(acc.id, {
          debit: net.gte(0) ? net.toNumber() : 0,
          credit: net.lt(0) ? net.abs().toNumber() : 0,
        });
      }
    }

    const allowedIds = this.resolveAllowedAccountIds(
      accounts,
      groups,
      query.groupIds,
      query.accountIds
    );
    const hasExplicitFilter =
      query.accountFilter !== 'ALL' || Boolean(allowedIds);

    let fullTotalDebits = new Decimal(0);
    let fullTotalCredits = new Decimal(0);
    let fullOpeningDebits = new Decimal(0);
    let fullOpeningCredits = new Decimal(0);
    let fullPeriodDebits = new Decimal(0);
    let fullPeriodCredits = new Decimal(0);
    let glArBalance = new Decimal(0);
    let glApBalance = new Decimal(0);

    const allLeaves: HierarchyAccountLeaf[] = [];
    const filteredLeaves: HierarchyAccountLeaf[] = [];

    for (const acc of accounts) {
      let openD = new Decimal(0);
      let openC = new Decimal(0);
      let perD = new Decimal(0);
      let perC = new Decimal(0);

      for (const line of acc.journalLines) {
        const d = new Decimal(line.debit.toString());
        const c = new Decimal(line.credit.toString());
        if (startCutOff && line.journalEntry.transactionDate < startCutOff) {
          openD = openD.add(d);
          openC = openC.add(c);
        } else {
          perD = perD.add(d);
          perC = perC.add(c);
        }
      }

      const sumDebit = BHDDecimal.roundBHD(openD.add(perD));
      const sumCredit = BHDDecimal.roundBHD(openC.add(perC));

      const splitNet = (d: Decimal, c: Decimal): [Decimal, Decimal] => {
        if (acc.normalBalance === 'DEBIT') {
          const net = BHDDecimal.roundBHD(d.sub(c));
          return net.gte(0) ? [net, new Decimal(0)] : [new Decimal(0), net.abs()];
        }
        const net = BHDDecimal.roundBHD(c.sub(d));
        return net.gte(0) ? [new Decimal(0), net] : [net.abs(), new Decimal(0)];
      };

      const [netDebit, netCredit] = splitNet(sumDebit, sumCredit);
      const [openingDebit, openingCredit] = startCutOff
        ? splitNet(BHDDecimal.roundBHD(openD), BHDDecimal.roundBHD(openC))
        : [new Decimal(0), new Decimal(0)];
      const periodDebit = BHDDecimal.roundBHD(perD);
      const periodCredit = BHDDecimal.roundBHD(perC);

      if (acc.code === '1200') glArBalance = BHDDecimal.roundBHD(sumDebit.sub(sumCredit));
      if (acc.code === '2010') glApBalance = BHDDecimal.roundBHD(sumCredit.sub(sumDebit));

      fullTotalDebits = fullTotalDebits.add(netDebit);
      fullTotalCredits = fullTotalCredits.add(netCredit);
      fullOpeningDebits = fullOpeningDebits.add(openingDebit);
      fullOpeningCredits = fullOpeningCredits.add(openingCredit);
      fullPeriodDebits = fullPeriodDebits.add(periodDebit);
      fullPeriodCredits = fullPeriodCredits.add(periodCredit);

      const hasTx =
        query.mode === 'RANGE'
          ? periodDebit.gt(0) || periodCredit.gt(0) || openingDebit.gt(0) || openingCredit.gt(0)
          : acc.journalLines.length > 0;

      const cmp = compareMap.get(acc.id);
      const leaf: HierarchyAccountLeaf = {
        id: acc.id,
        code: acc.code,
        name: acc.name,
        category: acc.category,
        normalBalance: acc.normalBalance,
        groupId: acc.groupId,
        hasTransactions: hasTx,
        totalDebit: sumDebit.toNumber(),
        totalCredit: sumCredit.toNumber(),
        debitBalance: netDebit.toNumber(),
        creditBalance: netCredit.toNumber(),
        ...(hasCompare
          ? {
              compareDebitBalance: cmp?.debit ?? 0,
              compareCreditBalance: cmp?.credit ?? 0,
            }
          : {}),
        ...(query.mode === 'RANGE'
          ? {
              openingDebit: openingDebit.toNumber(),
              openingCredit: openingCredit.toNumber(),
              periodDebit: periodDebit.toNumber(),
              periodCredit: periodCredit.toNumber(),
              closingDebit: netDebit.toNumber(),
              closingCredit: netCredit.toNumber(),
            }
          : {}),
      };

      allLeaves.push(leaf);

      const passesGroupAcc = !allowedIds || allowedIds.has(acc.id);
      const passesFilter = this.matchesAccountFilter(
        query.accountFilter,
        hasTx,
        leaf.debitBalance,
        leaf.creditBalance,
        leaf.periodDebit,
        leaf.periodCredit,
        leaf.compareDebitBalance,
        leaf.compareCreditBalance
      );

      if (passesGroupAcc && passesFilter) {
        filteredLeaves.push(leaf);
      }
    }

    fullTotalDebits = BHDDecimal.roundBHD(fullTotalDebits);
    fullTotalCredits = BHDDecimal.roundBHD(fullTotalCredits);
    const difference = BHDDecimal.roundBHD(fullTotalDebits.sub(fullTotalCredits));
    const isBalanced = difference.abs().lte(0.001);

    const hierarchy = this.buildHierarchySections(
      groups,
      ['ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE'],
      filteredLeaves,
      {
        includeRangeColumns: query.mode === 'RANGE',
        pruneEmptyGroups: hasExplicitFilter,
      }
    );

    const subledgerReconciliation = await this.computeSubledgerReconciliation(
      companyId,
      endCutOff,
      glArBalance,
      glApBalance
    );

    return {
      mode: query.mode,
      asOfDate: effectiveEndStr,
      startDate: effectiveStartStr ?? null,
      endDate: effectiveEndStr,
      compareAsOfDate: hasCompare ? query.compareAsOfDate! : null,
      totalDebits: fullTotalDebits.toNumber(),
      totalCredits: fullTotalCredits.toNumber(),
      difference: difference.toNumber(),
      isBalanced,
      ...(query.mode === 'RANGE'
        ? {
            openingTotalDebits: BHDDecimal.roundBHD(fullOpeningDebits).toNumber(),
            openingTotalCredits: BHDDecimal.roundBHD(fullOpeningCredits).toNumber(),
            periodTotalDebits: BHDDecimal.roundBHD(fullPeriodDebits).toNumber(),
            periodTotalCredits: BHDDecimal.roundBHD(fullPeriodCredits).toNumber(),
          }
        : {}),
      filteredTotalDebits: BHDDecimal.roundBHD(
        filteredLeaves.reduce((s, a) => s.add(a.debitBalance ?? 0), new Decimal(0))
      ).toNumber(),
      filteredTotalCredits: BHDDecimal.roundBHD(
        filteredLeaves.reduce((s, a) => s.add(a.creditBalance ?? 0), new Decimal(0))
      ).toNumber(),
      hierarchy,
      subledgerReconciliation,
      accounts: filteredLeaves,
    };
  }

  /**
   * 2. General Ledger Report:
   * Detailed transaction-level journal movements for a specific account or all accounts.
   */
  static async getGeneralLedger(companyId: string, query: GeneralLedgerQuery) {
    const startDate = query.startDate ? new Date(`${query.startDate}T00:00:00.000Z`) : new Date('2000-01-01');
    const endDate = query.endDate ? new Date(`${query.endDate}T23:59:59.999Z`) : new Date('2099-12-31');

    let targetAccount = null;
    if (query.accountId || query.accountCode) {
      targetAccount = await rawPrisma.account.findFirst({
        where: {
          companyId,
          ...(query.accountId ? { id: query.accountId } : {}),
          ...(query.accountCode ? { code: query.accountCode } : {}),
        },
      });

      if (!targetAccount) {
        throw new NotFoundError('Account', query.accountId || query.accountCode || '');
      }
    }

    const accountFilter = targetAccount ? { accountId: targetAccount.id } : {};

    const priorLines = await rawPrisma.journalLine.findMany({
      where: {
        ...accountFilter,
        journalEntry: {
          companyId,
          status: { in: ['POSTED', 'REVERSED'] },
          transactionDate: { lt: startDate },
        },
      },
      include: {
        account: { select: { normalBalance: true } },
      },
    });

    let openingBalance = new Decimal(0);
    for (const line of priorLines) {
      const d = new Decimal(line.debit.toString());
      const c = new Decimal(line.credit.toString());
      if (line.account.normalBalance === 'DEBIT') {
        openingBalance = openingBalance.add(d.sub(c));
      } else {
        openingBalance = openingBalance.add(c.sub(d));
      }
    }
    openingBalance = BHDDecimal.roundBHD(openingBalance);

    const [periodLines, totalCount] = await Promise.all([
      rawPrisma.journalLine.findMany({
        where: {
          ...accountFilter,
          journalEntry: {
            companyId,
            status: { in: ['POSTED', 'REVERSED'] },
            transactionDate: { gte: startDate, lte: endDate },
          },
        },
        include: {
          account: { select: { id: true, code: true, name: true, normalBalance: true } },
          journalEntry: {
            select: {
              id: true,
              entryNumber: true,
              referenceType: true,
              referenceId: true,
              transactionDate: true,
              description: true,
              createdAt: true,
            },
          },
        },
        orderBy: [
          { journalEntry: { transactionDate: 'asc' } },
          { journalEntry: { createdAt: 'asc' } },
        ],
        take: query.limit,
        skip: query.offset,
      }),
      rawPrisma.journalLine.count({
        where: {
          ...accountFilter,
          journalEntry: {
            companyId,
            status: { in: ['POSTED', 'REVERSED'] },
            transactionDate: { gte: startDate, lte: endDate },
          },
        },
      }),
    ]);

    let running = openingBalance;
    let periodDebits = new Decimal(0);
    let periodCredits = new Decimal(0);

    const movements = periodLines.map((l) => {
      const d = new Decimal(l.debit.toString());
      const c = new Decimal(l.credit.toString());

      periodDebits = periodDebits.add(d);
      periodCredits = periodCredits.add(c);

      if (l.account.normalBalance === 'DEBIT') {
        running = running.add(d.sub(c));
      } else {
        running = running.add(c.sub(d));
      }

      return {
        lineId: l.id,
        journalEntryId: l.journalEntry.id,
        entryNumber: l.journalEntry.entryNumber,
        referenceType: l.journalEntry.referenceType,
        transactionDate: l.journalEntry.transactionDate.toISOString().split('T')[0],
        accountCode: l.account.code,
        accountName: l.account.name,
        description: l.description || l.journalEntry.description,
        debit: d.toNumber(),
        credit: c.toNumber(),
        runningBalance: BHDDecimal.roundBHD(running).toNumber(),
      };
    });

    const closingBalance = BHDDecimal.roundBHD(running);

    return {
      account: targetAccount
        ? {
            id: targetAccount.id,
            code: targetAccount.code,
            name: targetAccount.name,
            category: targetAccount.category,
            normalBalance: targetAccount.normalBalance,
          }
        : null,
      startDate: query.startDate || null,
      endDate: query.endDate || null,
      openingBalance: openingBalance.toNumber(),
      periodDebits: BHDDecimal.roundBHD(periodDebits).toNumber(),
      periodCredits: BHDDecimal.roundBHD(periodCredits).toNumber(),
      closingBalance: closingBalance.toNumber(),
      totalEntries: totalCount,
      movements,
    };
  }

  /**
   * Computes Profit & Loss account amounts on Accrual basis from posted journal entries.
   */
  private static async computeAccrualPlAmounts(
    companyId: string,
    start: Date,
    end: Date
  ): Promise<{ amounts: Map<string, Decimal>; txAccounts: Set<string> }> {
    const lines = await rawPrisma.journalLine.findMany({
      where: {
        account: { category: { in: ['REVENUE', 'EXPENSE'] } },
        journalEntry: {
          companyId,
          status: { in: ['POSTED', 'REVERSED'] },
          transactionDate: { gte: start, lte: end },
        },
      },
      select: {
        accountId: true,
        debit: true,
        credit: true,
        account: { select: { category: true } },
      },
    });

    const amounts = new Map<string, Decimal>();
    const txAccounts = new Set<string>();
    for (const l of lines) {
      txAccounts.add(l.accountId);
      const d = new Decimal(l.debit.toString());
      const c = new Decimal(l.credit.toString());
      const delta = l.account.category === 'REVENUE' ? c.sub(d) : d.sub(c);
      amounts.set(l.accountId, (amounts.get(l.accountId) ?? new Decimal(0)).add(delta));
    }
    return { amounts, txAccounts };
  }

  /**
   * Computes Cash-Basis Profit & Loss from actual cash/bank settlements:
   * 1) Direct cash/bank JEs (excluding Receipt/Payment Voucher settlement JEs) prorated by cash fraction
   * 2) Settled `ReceiptAllocation`s prorated across linked invoice Revenue lines (excluding VAT)
   * 3) Settled `PaymentAllocation`s prorated across linked purchase bill Expense lines (excluding VAT)
   */
  private static async computeCashPlAmounts(
    companyId: string,
    start: Date,
    end: Date
  ): Promise<{ amounts: Map<string, Decimal>; txAccounts: Set<string> }> {
    const amounts = new Map<string, Decimal>();
    const txAccounts = new Set<string>();

    const addAmt = (accountId: string, delta: Decimal) => {
      txAccounts.add(accountId);
      amounts.set(accountId, (amounts.get(accountId) ?? new Decimal(0)).add(delta));
    };

    // 1. Direct cash/bank JEs in period (and split POS/Sales JEs)
    const periodEntries = await rawPrisma.journalEntry.findMany({
      where: {
        companyId,
        status: { in: ['POSTED', 'REVERSED'] },
        transactionDate: { gte: start, lte: end },
        referenceType: { notIn: ['RECEIPT_VOUCHER', 'PAYMENT_VOUCHER'] },
        lines: {
          some: { account: { category: { in: ['REVENUE', 'EXPENSE'] } } },
        },
      },
      include: {
        lines: {
          include: { account: { select: { id: true, code: true, category: true } } },
        },
      },
    });

    for (const entry of periodEntries) {
      let cashMovement = new Decimal(0);
      let arApMovement = new Decimal(0);
      for (const l of entry.lines) {
        const d = new Decimal(l.debit.toString());
        const c = new Decimal(l.credit.toString());
        if (CASH_BANK_CODES.has(l.account.code)) {
          cashMovement = cashMovement.add(d.sub(c).abs());
        } else if (CONTROL_AR_AP_CODES.has(l.account.code)) {
          arApMovement = arApMovement.add(d.sub(c).abs());
        }
      }

      if (cashMovement.lte(0)) continue;
      const totalSettledBase = cashMovement.add(arApMovement);
      const cashFraction =
        arApMovement.lte(0) || totalSettledBase.lte(0)
          ? new Decimal(1)
          : cashMovement.div(totalSettledBase);

      for (const l of entry.lines) {
        if (l.account.category !== 'REVENUE' && l.account.category !== 'EXPENSE') continue;
        const d = new Decimal(l.debit.toString());
        const c = new Decimal(l.credit.toString());
        const rawDelta = l.account.category === 'REVENUE' ? c.sub(d) : d.sub(c);
        addAmt(l.account.id, rawDelta.mul(cashFraction));
      }
    }

    // 2. Settled ReceiptAllocations in period -> prorated onto Invoice revenue lines
    const receiptAllocs = await rawPrisma.receiptAllocation.findMany({
      where: {
        companyId,
        receiptVoucherId: { not: null },
        receiptVoucher: {
          status: { not: 'VOID' },
          issueDate: { gte: start, lte: end },
        },
      },
      include: {
        invoice: {
          select: { id: true, saleId: true, total: true },
        },
      },
    });

    // 3. Settled PaymentAllocations in period -> prorated onto PurchaseBill expense lines
    const paymentAllocs = await rawPrisma.paymentAllocation.findMany({
      where: {
        companyId,
        paymentVoucherId: { not: null },
        paymentVoucher: {
          status: { not: 'VOID' },
          issueDate: { gte: start, lte: end },
        },
      },
      include: {
        purchaseBill: {
          select: { id: true, totalAmount: true, journalEntryId: true },
        },
        expense: {
          select: { id: true, total: true, journalEntryId: true },
        },
      },
    });

    const invoiceRefIds = Array.from(
      new Set(
        receiptAllocs
          .flatMap((a) => [a.invoice.id, a.invoice.saleId])
          .filter((id): id is string => Boolean(id))
      )
    );
    const billIds = Array.from(
      new Set(paymentAllocs.map((a) => a.purchaseBill?.id).filter((id): id is string => Boolean(id)))
    );
    const billJeIds = Array.from(
      new Set(
        paymentAllocs
          .flatMap((a) => [a.purchaseBill?.journalEntryId, a.expense?.journalEntryId])
          .filter((id): id is string => Boolean(id))
      )
    );

    const jeLinesByRefId = new Map<
      string,
      Array<{ debit: any; credit: any; account: { id: string; category: string } }>
    >();
    const jeLinesByEntryId = new Map<
      string,
      Array<{ debit: any; credit: any; account: { id: string; category: string } }>
    >();

    if (invoiceRefIds.length > 0 || billIds.length > 0 || billJeIds.length > 0) {
      const linkedEntries = await rawPrisma.journalEntry.findMany({
        where: {
          companyId,
          status: { in: ['POSTED', 'REVERSED'] },
          OR: [
            ...(invoiceRefIds.length > 0 || billIds.length > 0
              ? [{ referenceId: { in: [...invoiceRefIds, ...billIds] } }]
              : []),
            ...(billJeIds.length > 0 ? [{ id: { in: billJeIds } }] : []),
          ],
        },
        select: {
          id: true,
          referenceId: true,
          lines: {
            select: {
              debit: true,
              credit: true,
              account: { select: { id: true, category: true } },
            },
          },
        },
      });
      for (const je of linkedEntries) {
        jeLinesByEntryId.set(je.id, je.lines);
        if (je.referenceId) {
          jeLinesByRefId.set(je.referenceId, je.lines);
        }
      }
    }

    for (const alloc of receiptAllocs) {
      const invTotal = new Decimal(alloc.invoice.total.toString());
      const jeLines =
        jeLinesByRefId.get(alloc.invoice.id) ??
        (alloc.invoice.saleId ? jeLinesByRefId.get(alloc.invoice.saleId) : undefined);
      if (invTotal.lte(0) || !jeLines) continue;
      const ratio = new Decimal(alloc.amount.toString()).div(invTotal);
      for (const l of jeLines) {
        if (l.account.category !== 'REVENUE') continue;
        const netRev = new Decimal(l.credit.toString()).sub(new Decimal(l.debit.toString()));
        addAmt(l.account.id, netRev.mul(ratio));
      }
    }

    for (const alloc of paymentAllocs) {
      let targetTotal = new Decimal(0);
      let jeLines: Array<{ debit: any; credit: any; account: { id: string; category: string } }> | undefined;

      if (alloc.purchaseBill) {
        targetTotal = new Decimal(alloc.purchaseBill.totalAmount.toString());
        jeLines =
          (alloc.purchaseBill.journalEntryId
            ? jeLinesByEntryId.get(alloc.purchaseBill.journalEntryId)
            : undefined) ?? jeLinesByRefId.get(alloc.purchaseBill.id);
      } else if (alloc.expense) {
        targetTotal = new Decimal(alloc.expense.total.toString());
        jeLines = alloc.expense.journalEntryId
          ? jeLinesByEntryId.get(alloc.expense.journalEntryId)
          : undefined;
      }

      if (targetTotal.lte(0) || !jeLines) continue;
      const ratio = new Decimal(alloc.amount.toString()).div(targetTotal);
      for (const l of jeLines) {
        if (l.account.category !== 'EXPENSE') continue;
        const netExp = new Decimal(l.debit.toString()).sub(new Decimal(l.credit.toString()));
        addAmt(l.account.id, netExp.mul(ratio));
      }
    }

    return { amounts, txAccounts };
  }

  /**
   * 3. Profit & Loss (P&L / Income Statement):
   * Supports Accrual (default) & Cash basis, AccountGroup hierarchy, period comparison, and filtering.
   */
  static async getProfitAndLoss(
    companyId: string,
    startOrQuery?: string | Partial<ProfitAndLossQuery>,
    endDateArg?: string
  ) {
    const query: ProfitAndLossQuery =
      typeof startOrQuery === 'object' && startOrQuery !== null
        ? {
            startDate: startOrQuery.startDate,
            endDate: startOrQuery.endDate,
            basis: startOrQuery.basis ?? 'ACCRUAL',
            compareStartDate: startOrQuery.compareStartDate,
            compareEndDate: startOrQuery.compareEndDate,
            accountFilter: startOrQuery.accountFilter ?? 'ALL',
            groupIds: startOrQuery.groupIds,
            accountIds: startOrQuery.accountIds,
          }
        : {
            startDate: startOrQuery,
            endDate: endDateArg,
            basis: 'ACCRUAL',
            accountFilter: 'ALL',
          };

    this.validateRange(query.startDate, query.endDate, 'current period');
    if (query.compareStartDate || query.compareEndDate) {
      if (!query.compareStartDate || !query.compareEndDate) {
        throw new BadRequestError('Both compareStartDate and compareEndDate are required for comparison.');
      }
      this.validateRange(query.compareStartDate, query.compareEndDate, 'comparison period');
    }

    const start = query.startDate ? new Date(`${query.startDate}T00:00:00.000Z`) : new Date('2000-01-01T00:00:00.000Z');
    const end = query.endDate ? new Date(`${query.endDate}T23:59:59.999Z`) : new Date();
    const hasCompare = Boolean(query.compareStartDate && query.compareEndDate);
    const cmpStart = query.compareStartDate ? new Date(`${query.compareStartDate}T00:00:00.000Z`) : null;
    const cmpEnd = query.compareEndDate ? new Date(`${query.compareEndDate}T23:59:59.999Z`) : null;

    const [groups, accounts, currentRes, compareRes] = await Promise.all([
      rawPrisma.accountGroup.findMany({
        where: { companyId, isActive: true },
        orderBy: [{ sortOrder: 'asc' }, { name: 'asc' }],
      }),
      rawPrisma.account.findMany({
        where: { companyId, category: { in: ['REVENUE', 'EXPENSE'] } },
        orderBy: { code: 'asc' },
      }),
      query.basis === 'CASH'
        ? this.computeCashPlAmounts(companyId, start, end)
        : this.computeAccrualPlAmounts(companyId, start, end),
      hasCompare && cmpStart && cmpEnd
        ? query.basis === 'CASH'
          ? this.computeCashPlAmounts(companyId, cmpStart, cmpEnd)
          : this.computeAccrualPlAmounts(companyId, cmpStart, cmpEnd)
        : Promise.resolve(null),
    ]);

    const allowedIds = this.resolveAllowedAccountIds(
      accounts,
      groups,
      query.groupIds,
      query.accountIds
    );
    const hasExplicitFilter = query.accountFilter !== 'ALL' || Boolean(allowedIds);

    let totalRevenue = new Decimal(0);
    let totalCogs = new Decimal(0);
    let totalExpenses = new Decimal(0);
    let cmpTotalRevenue = new Decimal(0);
    let cmpTotalCogs = new Decimal(0);
    let cmpTotalExpenses = new Decimal(0);

    const revenueAccounts: any[] = [];
    const cogsAccounts: any[] = [];
    const expenseAccounts: any[] = [];
    const incomeLeaves: HierarchyAccountLeaf[] = [];
    const expenseLeaves: HierarchyAccountLeaf[] = [];

    for (const acc of accounts) {
      if (allowedIds && !allowedIds.has(acc.id)) continue;

      const curNet = BHDDecimal.roundBHD(currentRes.amounts.get(acc.id) ?? 0);
      const cmpNet = BHDDecimal.roundBHD(compareRes?.amounts.get(acc.id) ?? 0);
      const hasTx =
        currentRes.txAccounts.has(acc.id) || (compareRes?.txAccounts.has(acc.id) ?? false);

      if (acc.category === 'REVENUE') {
        totalRevenue = totalRevenue.add(curNet);
        if (hasCompare) cmpTotalRevenue = cmpTotalRevenue.add(cmpNet);
      } else if (acc.code.startsWith('5')) {
        totalCogs = totalCogs.add(curNet);
        if (hasCompare) cmpTotalCogs = cmpTotalCogs.add(cmpNet);
      } else {
        totalExpenses = totalExpenses.add(curNet);
        if (hasCompare) cmpTotalExpenses = cmpTotalExpenses.add(cmpNet);
      }

      if (
        !this.matchesAccountFilter(
          query.accountFilter,
          hasTx,
          curNet.toNumber(),
          hasCompare ? cmpNet.toNumber() : undefined
        )
      ) {
        continue;
      }

      const diff = hasCompare ? BHDDecimal.roundBHD(curNet.sub(cmpNet)).toNumber() : undefined;
      const pct = hasCompare ? this.computePctChange(curNet.toNumber(), cmpNet.toNumber()) : undefined;

      const flatItem = {
        id: acc.id,
        code: acc.code,
        name: acc.name,
        amount: curNet.toNumber(),
        ...(hasCompare ? { compareAmount: cmpNet.toNumber(), difference: diff, changePct: pct } : {}),
      };

      const leaf: HierarchyAccountLeaf = {
        id: acc.id,
        code: acc.code,
        name: acc.name,
        category: acc.category,
        normalBalance: acc.normalBalance,
        groupId: acc.groupId,
        hasTransactions: hasTx,
        amount: curNet.toNumber(),
        ...(hasCompare ? { compareAmount: cmpNet.toNumber(), difference: diff, changePct: pct } : {}),
      };

      if (acc.category === 'REVENUE') {
        revenueAccounts.push(flatItem);
        incomeLeaves.push(leaf);
      } else if (acc.code.startsWith('5')) {
        cogsAccounts.push(flatItem);
        expenseLeaves.push(leaf);
      } else {
        expenseAccounts.push(flatItem);
        expenseLeaves.push(leaf);
      }
    }

    totalRevenue = BHDDecimal.roundBHD(totalRevenue);
    totalCogs = BHDDecimal.roundBHD(totalCogs);
    totalExpenses = BHDDecimal.roundBHD(totalExpenses);
    const totalAllExpenses = BHDDecimal.roundBHD(totalCogs.add(totalExpenses));
    const grossProfit = BHDDecimal.roundBHD(totalRevenue.sub(totalCogs));
    const grossMarginPct = totalRevenue.isZero()
      ? 0
      : grossProfit.div(totalRevenue).mul(100).toDecimalPlaces(2).toNumber();
    const netProfit = BHDDecimal.roundBHD(totalRevenue.sub(totalAllExpenses));
    const netProfitMarginPct = totalRevenue.isZero()
      ? 0
      : netProfit.div(totalRevenue).mul(100).toDecimalPlaces(2).toNumber();

    const cmpTotalAllExp = BHDDecimal.roundBHD(cmpTotalCogs.add(cmpTotalExpenses));
    const cmpGrossProfit = BHDDecimal.roundBHD(cmpTotalRevenue.sub(cmpTotalCogs));
    const cmpNetProfit = BHDDecimal.roundBHD(cmpTotalRevenue.sub(cmpTotalAllExp));

    const incomeHierarchy = this.buildHierarchySections(groups, ['INCOME'], incomeLeaves, {
      includeComparison: hasCompare,
      pruneEmptyGroups: hasExplicitFilter,
    });
    const expenseHierarchy = this.buildHierarchySections(groups, ['EXPENSE'], expenseLeaves, {
      includeComparison: hasCompare,
      pruneEmptyGroups: hasExplicitFilter,
    });

    return {
      basis: query.basis,
      period: {
        startDate: query.startDate || null,
        endDate: query.endDate || end.toISOString().split('T')[0],
      },
      comparisonPeriod: hasCompare
        ? {
            startDate: query.compareStartDate!,
            endDate: query.compareEndDate!,
          }
        : null,
      revenue: {
        accounts: revenueAccounts,
        total: totalRevenue.toNumber(),
        ...(hasCompare
          ? {
              compareTotal: BHDDecimal.roundBHD(cmpTotalRevenue).toNumber(),
              difference: BHDDecimal.roundBHD(totalRevenue.sub(cmpTotalRevenue)).toNumber(),
              changePct: this.computePctChange(totalRevenue.toNumber(), cmpTotalRevenue.toNumber()),
            }
          : {}),
      },
      costOfGoodsSold: {
        accounts: cogsAccounts,
        total: totalCogs.toNumber(),
      },
      grossProfit: grossProfit.toNumber(),
      grossMarginPercentage: grossMarginPct,
      operatingExpenses: {
        accounts: expenseAccounts,
        total: totalExpenses.toNumber(),
      },
      totalExpenses: totalAllExpenses.toNumber(),
      ...(hasCompare
        ? {
            compareTotalExpenses: cmpTotalAllExp.toNumber(),
            expensesDifference: BHDDecimal.roundBHD(totalAllExpenses.sub(cmpTotalAllExp)).toNumber(),
            expensesChangePct: this.computePctChange(totalAllExpenses.toNumber(), cmpTotalAllExp.toNumber()),
            compareGrossProfit: BHDDecimal.roundBHD(cmpGrossProfit).toNumber(),
            compareNetProfit: BHDDecimal.roundBHD(cmpNetProfit).toNumber(),
            netProfitDifference: BHDDecimal.roundBHD(netProfit.sub(cmpNetProfit)).toNumber(),
            netProfitChangePct: this.computePctChange(netProfit.toNumber(), cmpNetProfit.toNumber()),
          }
        : {}),
      netProfit: netProfit.toNumber(),
      netProfitMarginPercentage: netProfitMarginPct,
      hierarchy: {
        income: incomeHierarchy,
        expenses: expenseHierarchy,
      },
    };
  }

  /**
   * Computes point-in-time Balance Sheet snapshot at `cutOff`, separating prior-year unclosed earnings
   * into Retained Earnings and current-fiscal-year net earnings into Current Period Profit / Loss.
   */
  private static async computeBalanceSheetSnapshot(
    companyId: string,
    cutOff: Date,
    fyMonth: number,
    fyDay: number
  ) {
    const fyStart = this.resolveFiscalYearStart(cutOff, fyMonth, fyDay);

    const accounts = await rawPrisma.account.findMany({
      where: { companyId },
      include: {
        journalLines: {
          where: {
            journalEntry: {
              companyId,
              status: { in: ['POSTED', 'REVERSED'] },
              transactionDate: { lte: cutOff },
            },
          },
          include: {
            journalEntry: { select: { transactionDate: true } },
          },
        },
      },
      orderBy: { code: 'asc' },
    });

    let totalAssets = new Decimal(0);
    let totalLiabilities = new Decimal(0);
    let baseEquity = new Decimal(0);
    let priorYearsEarnings = new Decimal(0);
    let currentPeriodEarnings = new Decimal(0);

    const byAccountId = new Map<
      string,
      { amount: Decimal; hasTx: boolean; category: string; code: string; name: string; normalBalance: string; groupId: string | null }
    >();

    for (const acc of accounts) {
      let sumDebit = new Decimal(0);
      let sumCredit = new Decimal(0);
      let priorRevExp = new Decimal(0);
      let currentRevExp = new Decimal(0);

      for (const line of acc.journalLines) {
        const d = new Decimal(line.debit.toString());
        const c = new Decimal(line.credit.toString());
        sumDebit = sumDebit.add(d);
        sumCredit = sumCredit.add(c);

        if (acc.category === 'REVENUE' || acc.category === 'EXPENSE') {
          const delta = acc.category === 'REVENUE' ? c.sub(d) : d.sub(c);
          if (line.journalEntry.transactionDate < fyStart) {
            priorRevExp = acc.category === 'REVENUE'
              ? priorRevExp.add(delta)
              : priorRevExp.sub(delta);
          } else {
            currentRevExp = acc.category === 'REVENUE'
              ? currentRevExp.add(delta)
              : currentRevExp.sub(delta);
          }
        }
      }

      if (acc.category === 'ASSET') {
        const net = BHDDecimal.roundBHD(sumDebit.sub(sumCredit));
        totalAssets = totalAssets.add(net);
        byAccountId.set(acc.id, {
          amount: net,
          hasTx: acc.journalLines.length > 0,
          category: acc.category,
          code: acc.code,
          name: acc.name,
          normalBalance: acc.normalBalance,
          groupId: acc.groupId,
        });
      } else if (acc.category === 'LIABILITY') {
        const net = BHDDecimal.roundBHD(sumCredit.sub(sumDebit));
        totalLiabilities = totalLiabilities.add(net);
        byAccountId.set(acc.id, {
          amount: net,
          hasTx: acc.journalLines.length > 0,
          category: acc.category,
          code: acc.code,
          name: acc.name,
          normalBalance: acc.normalBalance,
          groupId: acc.groupId,
        });
      } else if (acc.category === 'EQUITY') {
        const net = BHDDecimal.roundBHD(sumCredit.sub(sumDebit));
        baseEquity = baseEquity.add(net);
        byAccountId.set(acc.id, {
          amount: net,
          hasTx: acc.journalLines.length > 0,
          category: acc.category,
          code: acc.code,
          name: acc.name,
          normalBalance: acc.normalBalance,
          groupId: acc.groupId,
        });
      } else {
        priorYearsEarnings = priorYearsEarnings.add(priorRevExp);
        currentPeriodEarnings = currentPeriodEarnings.add(currentRevExp);
      }
    }

    priorYearsEarnings = BHDDecimal.roundBHD(priorYearsEarnings);
    currentPeriodEarnings = BHDDecimal.roundBHD(currentPeriodEarnings);
    totalAssets = BHDDecimal.roundBHD(totalAssets);
    totalLiabilities = BHDDecimal.roundBHD(totalLiabilities);

    const totalEquity = BHDDecimal.roundBHD(
      baseEquity.add(priorYearsEarnings).add(currentPeriodEarnings)
    );
    const totalLiabilitiesAndEquity = BHDDecimal.roundBHD(totalLiabilities.add(totalEquity));
    const discrepancy = BHDDecimal.roundBHD(totalAssets.sub(totalLiabilitiesAndEquity));

    return {
      fyStart: fyStart.toISOString().split('T')[0],
      accounts,
      byAccountId,
      totalAssets,
      totalLiabilities,
      baseEquity: BHDDecimal.roundBHD(baseEquity),
      priorYearsEarnings,
      currentPeriodEarnings,
      totalEquity,
      totalLiabilitiesAndEquity,
      discrepancy,
      isBalanced: discrepancy.abs().lte(0.001),
    };
  }

  /**
   * 4. Balance Sheet:
   * Assets = Liabilities + Equity (including prior unclosed earnings in Retained Earnings
   * and current-fiscal-year Profit / Loss), with AccountGroup hierarchy & As-Of comparison.
   */
  static async getBalanceSheet(
    companyId: string,
    asOfOrQuery?: string | Partial<BalanceSheetQuery>
  ) {
    const query: BalanceSheetQuery =
      typeof asOfOrQuery === 'object' && asOfOrQuery !== null
        ? {
            asOfDate: asOfOrQuery.asOfDate,
            compareAsOfDate: asOfOrQuery.compareAsOfDate,
            accountFilter: asOfOrQuery.accountFilter ?? 'ALL',
            groupIds: asOfOrQuery.groupIds,
            accountIds: asOfOrQuery.accountIds,
          }
        : {
            asOfDate: asOfOrQuery,
            accountFilter: 'ALL',
          };

    const company = await rawPrisma.company.findUnique({
      where: { id: companyId },
      select: { fiscalYearStartMonth: true, fiscalYearStartDay: true },
    });
    const fyMonth = company?.fiscalYearStartMonth ?? 1;
    const fyDay = company?.fiscalYearStartDay ?? 1;

    const cutOff = query.asOfDate ? new Date(`${query.asOfDate}T23:59:59.999Z`) : new Date();
    const hasCompare = Boolean(query.compareAsOfDate);
    const cmpCutOff = query.compareAsOfDate
      ? new Date(`${query.compareAsOfDate}T23:59:59.999Z`)
      : null;

    const [groups, currentSnap, compareSnap] = await Promise.all([
      rawPrisma.accountGroup.findMany({
        where: { companyId, isActive: true },
        orderBy: [{ sortOrder: 'asc' }, { name: 'asc' }],
      }),
      this.computeBalanceSheetSnapshot(companyId, cutOff, fyMonth, fyDay),
      cmpCutOff ? this.computeBalanceSheetSnapshot(companyId, cmpCutOff, fyMonth, fyDay) : Promise.resolve(null),
    ]);

    const bsAccounts = currentSnap.accounts.filter((a) =>
      ['ASSET', 'LIABILITY', 'EQUITY'].includes(a.category)
    );
    const allowedIds = this.resolveAllowedAccountIds(
      bsAccounts,
      groups,
      query.groupIds,
      query.accountIds
    );
    const hasExplicitFilter = query.accountFilter !== 'ALL' || Boolean(allowedIds);

    const assetAccounts: any[] = [];
    const liabilityAccounts: any[] = [];
    const equityAccounts: any[] = [];
    const assetLeaves: HierarchyAccountLeaf[] = [];
    const liabilityLeaves: HierarchyAccountLeaf[] = [];
    const equityLeaves: HierarchyAccountLeaf[] = [];

    const retainedGroupId =
      groups.find((g) => g.rootType === 'EQUITY' && g.name.toLowerCase().includes('retained'))?.id ??
      groups.find((g) => g.rootType === 'EQUITY' && g.parentGroupId !== null)?.id ??
      null;

    for (const acc of bsAccounts) {
      if (allowedIds && !allowedIds.has(acc.id)) continue;

      const cur = currentSnap.byAccountId.get(acc.id)!;
      const cmp = compareSnap?.byAccountId.get(acc.id);

      // Roll prior unclosed fiscal-year earnings into Retained Earnings (3020)
      const isRetainedEarningsAccount = acc.code === '3020';
      const curAmt = isRetainedEarningsAccount
        ? BHDDecimal.roundBHD(cur.amount.add(currentSnap.priorYearsEarnings))
        : cur.amount;
      const cmpAmt = compareSnap
        ? isRetainedEarningsAccount
          ? BHDDecimal.roundBHD((cmp?.amount ?? new Decimal(0)).add(compareSnap.priorYearsEarnings))
          : BHDDecimal.roundBHD(cmp?.amount ?? 0)
        : null;

      const hasTx = cur.hasTx || (cmp?.hasTx ?? false) || (isRetainedEarningsAccount && !currentSnap.priorYearsEarnings.isZero());
      if (
        !this.matchesAccountFilter(
          query.accountFilter,
          hasTx,
          curAmt.toNumber(),
          cmpAmt?.toNumber()
        )
      ) {
        continue;
      }

      const diff = cmpAmt ? BHDDecimal.roundBHD(curAmt.sub(cmpAmt)).toNumber() : undefined;
      const pct = cmpAmt ? this.computePctChange(curAmt.toNumber(), cmpAmt.toNumber()) : undefined;

      const flatItem = {
        id: acc.id,
        code: acc.code,
        name: acc.name,
        amount: curAmt.toNumber(),
        ...(cmpAmt ? { compareAmount: cmpAmt.toNumber(), difference: diff, changePct: pct } : {}),
      };

      const leaf: HierarchyAccountLeaf = {
        id: acc.id,
        code: acc.code,
        name: acc.name,
        category: acc.category,
        normalBalance: acc.normalBalance,
        groupId: acc.groupId,
        hasTransactions: hasTx,
        amount: curAmt.toNumber(),
        ...(cmpAmt ? { compareAmount: cmpAmt.toNumber(), difference: diff, changePct: pct } : {}),
      };

      if (acc.category === 'ASSET') {
        assetAccounts.push(flatItem);
        assetLeaves.push(leaf);
      } else if (acc.category === 'LIABILITY') {
        liabilityAccounts.push(flatItem);
        liabilityLeaves.push(leaf);
      } else {
        equityAccounts.push(flatItem);
        equityLeaves.push(leaf);
      }
    }

    // Add explicit synthetic line under Equity for Current Period Profit / Loss (never double-counted)
    if (!allowedIds) {
      const curPl = currentSnap.currentPeriodEarnings.toNumber();
      const cmpPl = compareSnap?.currentPeriodEarnings.toNumber();
      if (
        this.matchesAccountFilter(
          query.accountFilter,
          Math.abs(curPl) > 0.0001 || (cmpPl !== undefined && Math.abs(cmpPl) > 0.0001),
          curPl,
          cmpPl
        )
      ) {
        equityLeaves.push({
          id: 'current-period-earnings',
          code: '3099',
          name: 'Current Period Profit / Loss',
          category: 'EQUITY',
          normalBalance: 'CREDIT',
          groupId: retainedGroupId,
          hasTransactions: Math.abs(curPl) > 0.0001,
          amount: curPl,
          ...(compareSnap
            ? {
                compareAmount: cmpPl ?? 0,
                difference: BHDDecimal.roundBHD(new Decimal(curPl).sub(cmpPl ?? 0)).toNumber(),
                changePct: this.computePctChange(curPl, cmpPl ?? 0),
              }
            : {}),
        });
      }
    }

    const hierarchy = {
      assets: this.buildHierarchySections(groups, ['ASSET'], assetLeaves, {
        includeComparison: hasCompare,
        pruneEmptyGroups: hasExplicitFilter,
      }),
      liabilities: this.buildHierarchySections(groups, ['LIABILITY'], liabilityLeaves, {
        includeComparison: hasCompare,
        pruneEmptyGroups: hasExplicitFilter,
      }),
      equity: this.buildHierarchySections(groups, ['EQUITY'], equityLeaves, {
        includeComparison: hasCompare,
        pruneEmptyGroups: hasExplicitFilter,
      }),
    };

    const totalCurrentAndPriorEarnings = BHDDecimal.roundBHD(
      currentSnap.priorYearsEarnings.add(currentSnap.currentPeriodEarnings)
    );

    return {
      asOfDate: cutOff.toISOString().split('T')[0],
      fiscalYearStart: currentSnap.fyStart,
      compareAsOfDate: query.compareAsOfDate ?? null,
      assets: {
        accounts: assetAccounts,
        total: currentSnap.totalAssets.toNumber(),
        ...(compareSnap
          ? {
              compareTotal: compareSnap.totalAssets.toNumber(),
              difference: BHDDecimal.roundBHD(currentSnap.totalAssets.sub(compareSnap.totalAssets)).toNumber(),
            }
          : {}),
      },
      liabilities: {
        accounts: liabilityAccounts,
        total: currentSnap.totalLiabilities.toNumber(),
        ...(compareSnap
          ? {
              compareTotal: compareSnap.totalLiabilities.toNumber(),
              difference: BHDDecimal.roundBHD(
                currentSnap.totalLiabilities.sub(compareSnap.totalLiabilities)
              ).toNumber(),
            }
          : {}),
      },
      equity: {
        accounts: equityAccounts,
        baseEquity: currentSnap.baseEquity.toNumber(),
        priorYearsEarnings: currentSnap.priorYearsEarnings.toNumber(),
        currentPeriodEarnings: totalCurrentAndPriorEarnings.toNumber(),
        currentFiscalYearEarnings: currentSnap.currentPeriodEarnings.toNumber(),
        total: currentSnap.totalEquity.toNumber(),
        ...(compareSnap
          ? {
              compareTotal: compareSnap.totalEquity.toNumber(),
              difference: BHDDecimal.roundBHD(currentSnap.totalEquity.sub(compareSnap.totalEquity)).toNumber(),
            }
          : {}),
      },
      totalLiabilitiesAndEquity: currentSnap.totalLiabilitiesAndEquity.toNumber(),
      ...(compareSnap
        ? {
            compareTotalLiabilitiesAndEquity: compareSnap.totalLiabilitiesAndEquity.toNumber(),
            liabilitiesAndEquityDifference: BHDDecimal.roundBHD(
              currentSnap.totalLiabilitiesAndEquity.sub(compareSnap.totalLiabilitiesAndEquity)
            ).toNumber(),
          }
        : {}),
      discrepancy: currentSnap.discrepancy.toNumber(),
      isBalanced: currentSnap.isBalanced,
      hierarchy,
    };
  }
}
