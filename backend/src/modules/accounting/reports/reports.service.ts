import Decimal from 'decimal.js';
import { rawPrisma } from '../../../core/database/prisma.client.js';
import { NotFoundError } from '../../../core/errors/app.error.js';
import { BHDDecimal } from '../../../core/math/decimal.util.js';
import { GeneralLedgerQuery } from './reports.schemas.js';

export class ReportsService {
  /**
   * 1. Trial Balance Report:
   * Aggregates posted debits and credits across all accounts in the Chart of Accounts,
   * verifying that Total Debits == Total Credits.
   */
  static async getTrialBalance(companyId: string, asOfDate?: string) {
    const cutOff = asOfDate ? new Date(`${asOfDate}T23:59:59.999Z`) : new Date();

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
        },
      },
      orderBy: [{ category: 'asc' }, { code: 'asc' }],
    });

    let reportTotalDebits = new Decimal(0);
    let reportTotalCredits = new Decimal(0);

    const accountRows = accounts.map((acc) => {
      let sumDebit = new Decimal(0);
      let sumCredit = new Decimal(0);

      for (const line of acc.journalLines) {
        sumDebit = sumDebit.add(new Decimal(line.debit.toString()));
        sumCredit = sumCredit.add(new Decimal(line.credit.toString()));
      }

      sumDebit = BHDDecimal.roundBHD(sumDebit);
      sumCredit = BHDDecimal.roundBHD(sumCredit);

      let netDebit = new Decimal(0);
      let netCredit = new Decimal(0);

      if (acc.normalBalance === 'DEBIT') {
        const net = sumDebit.sub(sumCredit);
        if (net.greaterThanOrEqualTo(0)) {
          netDebit = net;
        } else {
          netCredit = net.abs();
        }
      } else {
        const net = sumCredit.sub(sumDebit);
        if (net.greaterThanOrEqualTo(0)) {
          netCredit = net;
        } else {
          netDebit = net.abs();
        }
      }

      reportTotalDebits = reportTotalDebits.add(netDebit);
      reportTotalCredits = reportTotalCredits.add(netCredit);

      return {
        id: acc.id,
        code: acc.code,
        name: acc.name,
        category: acc.category,
        normalBalance: acc.normalBalance,
        totalDebit: sumDebit.toNumber(),
        totalCredit: sumCredit.toNumber(),
        debitBalance: netDebit.toNumber(),
        creditBalance: netCredit.toNumber(),
      };
    });

    reportTotalDebits = BHDDecimal.roundBHD(reportTotalDebits);
    reportTotalCredits = BHDDecimal.roundBHD(reportTotalCredits);

    const isBalanced = reportTotalDebits.equals(reportTotalCredits);

    return {
      asOfDate: cutOff.toISOString().split('T')[0],
      totalDebits: reportTotalDebits.toNumber(),
      totalCredits: reportTotalCredits.toNumber(),
      isBalanced,
      accounts: accountRows,
    };
  }

  /**
   * 2. General Ledger Report:
   * Detailed transaction-level journal movements for a specific account or all accounts.
   */
  static async getGeneralLedger(companyId: string, query: GeneralLedgerQuery) {
    const startDate = query.startDate ? new Date(`${query.startDate}T00:00:00.000Z`) : new Date('2000-01-01');
    const endDate = query.endDate ? new Date(`${query.endDate}T23:59:59.999Z`) : new Date('2099-12-31');

    // Resolve target account if specified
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

    // 1. Calculate opening balance (all posted entries strictly before startDate)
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

    // 2. Fetch period movements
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
   * 3. Profit & Loss (P&L / Income Statement):
   * Revenue - Cost of Goods Sold = Gross Profit
   * Gross Profit - Operating Expenses = Net Operating Profit
   */
  static async getProfitAndLoss(companyId: string, startDate?: string, endDate?: string) {
    const start = startDate ? new Date(`${startDate}T00:00:00.000Z`) : new Date('2000-01-01');
    const end = endDate ? new Date(`${endDate}T23:59:59.999Z`) : new Date();

    const accounts = await rawPrisma.account.findMany({
      where: {
        companyId,
        category: { in: ['REVENUE', 'EXPENSE'] },
      },
      include: {
        journalLines: {
          where: {
            journalEntry: {
              companyId,
              status: { in: ['POSTED', 'REVERSED'] },
              transactionDate: { gte: start, lte: end },
            },
          },
        },
      },
      orderBy: { code: 'asc' },
    });

    let totalRevenue = new Decimal(0);
    let totalCogs = new Decimal(0);
    let totalExpenses = new Decimal(0);

    const revenueAccounts: any[] = [];
    const cogsAccounts: any[] = [];
    const expenseAccounts: any[] = [];

    for (const acc of accounts) {
      let sumDebit = new Decimal(0);
      let sumCredit = new Decimal(0);

      for (const line of acc.journalLines) {
        sumDebit = sumDebit.add(new Decimal(line.debit.toString()));
        sumCredit = sumCredit.add(new Decimal(line.credit.toString()));
      }

      if (acc.category === 'REVENUE') {
        // Revenue normal balance is CREDIT (credit - debit)
        const net = BHDDecimal.roundBHD(sumCredit.sub(sumDebit));
        totalRevenue = totalRevenue.add(net);
        revenueAccounts.push({
          code: acc.code,
          name: acc.name,
          amount: net.toNumber(),
        });
      } else if (acc.category === 'EXPENSE') {
        // Expense normal balance is DEBIT (debit - credit)
        const net = BHDDecimal.roundBHD(sumDebit.sub(sumCredit));

        // Account code 5xxx is Cost of Goods Sold
        if (acc.code.startsWith('5')) {
          totalCogs = totalCogs.add(net);
          cogsAccounts.push({
            code: acc.code,
            name: acc.name,
            amount: net.toNumber(),
          });
        } else {
          // Account code 6xxx is Operating Expenses
          totalExpenses = totalExpenses.add(net);
          expenseAccounts.push({
            code: acc.code,
            name: acc.name,
            amount: net.toNumber(),
          });
        }
      }
    }

    totalRevenue = BHDDecimal.roundBHD(totalRevenue);
    totalCogs = BHDDecimal.roundBHD(totalCogs);
    totalExpenses = BHDDecimal.roundBHD(totalExpenses);

    const grossProfit = BHDDecimal.roundBHD(totalRevenue.sub(totalCogs));
    const grossMarginPct = totalRevenue.isZero()
      ? 0
      : grossProfit.div(totalRevenue).mul(100).toDecimalPlaces(2).toNumber();

    const netProfit = BHDDecimal.roundBHD(grossProfit.sub(totalExpenses));
    const netProfitMarginPct = totalRevenue.isZero()
      ? 0
      : netProfit.div(totalRevenue).mul(100).toDecimalPlaces(2).toNumber();

    return {
      period: {
        startDate: startDate || null,
        endDate: endDate || end.toISOString().split('T')[0],
      },
      revenue: {
        accounts: revenueAccounts,
        total: totalRevenue.toNumber(),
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
      netProfit: netProfit.toNumber(),
      netProfitMarginPercentage: netProfitMarginPct,
    };
  }

  /**
   * 4. Balance Sheet:
   * Assets = Liabilities + Equity (including current period earnings)
   */
  static async getBalanceSheet(companyId: string, asOfDate?: string) {
    const cutOff = asOfDate ? new Date(`${asOfDate}T23:59:59.999Z`) : new Date();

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
        },
      },
      orderBy: { code: 'asc' },
    });

    let totalAssets = new Decimal(0);
    let totalLiabilities = new Decimal(0);
    let baseEquity = new Decimal(0);

    let cumulativeRevenue = new Decimal(0);
    let cumulativeExpense = new Decimal(0);

    const assetAccounts: any[] = [];
    const liabilityAccounts: any[] = [];
    const equityAccounts: any[] = [];

    for (const acc of accounts) {
      let sumDebit = new Decimal(0);
      let sumCredit = new Decimal(0);

      for (const line of acc.journalLines) {
        sumDebit = sumDebit.add(new Decimal(line.debit.toString()));
        sumCredit = sumCredit.add(new Decimal(line.credit.toString()));
      }

      if (acc.category === 'ASSET') {
        const net = BHDDecimal.roundBHD(sumDebit.sub(sumCredit));
        totalAssets = totalAssets.add(net);
        assetAccounts.push({
          code: acc.code,
          name: acc.name,
          amount: net.toNumber(),
        });
      } else if (acc.category === 'LIABILITY') {
        const net = BHDDecimal.roundBHD(sumCredit.sub(sumDebit));
        totalLiabilities = totalLiabilities.add(net);
        liabilityAccounts.push({
          code: acc.code,
          name: acc.name,
          amount: net.toNumber(),
        });
      } else if (acc.category === 'EQUITY') {
        const net = BHDDecimal.roundBHD(sumCredit.sub(sumDebit));
        baseEquity = baseEquity.add(net);
        equityAccounts.push({
          code: acc.code,
          name: acc.name,
          amount: net.toNumber(),
        });
      } else if (acc.category === 'REVENUE') {
        cumulativeRevenue = cumulativeRevenue.add(sumCredit.sub(sumDebit));
      } else if (acc.category === 'EXPENSE') {
        cumulativeExpense = cumulativeExpense.add(sumDebit.sub(sumCredit));
      }
    }

    // Retained Earnings / Current Period Net Earnings from Inception up to asOfDate
    const currentPeriodEarnings = BHDDecimal.roundBHD(cumulativeRevenue.sub(cumulativeExpense));
    const totalEquity = BHDDecimal.roundBHD(baseEquity.add(currentPeriodEarnings));

    totalAssets = BHDDecimal.roundBHD(totalAssets);
    totalLiabilities = BHDDecimal.roundBHD(totalLiabilities);

    const totalLiabilitiesAndEquity = BHDDecimal.roundBHD(totalLiabilities.add(totalEquity));
    const isBalanced = totalAssets.equals(totalLiabilitiesAndEquity);

    return {
      asOfDate: cutOff.toISOString().split('T')[0],
      assets: {
        accounts: assetAccounts,
        total: totalAssets.toNumber(),
      },
      liabilities: {
        accounts: liabilityAccounts,
        total: totalLiabilities.toNumber(),
      },
      equity: {
        accounts: equityAccounts,
        baseEquity: baseEquity.toNumber(),
        currentPeriodEarnings: currentPeriodEarnings.toNumber(),
        total: totalEquity.toNumber(),
      },
      totalLiabilitiesAndEquity: totalLiabilitiesAndEquity.toNumber(),
      isBalanced,
    };
  }
}
