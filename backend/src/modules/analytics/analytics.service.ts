import Decimal from 'decimal.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { ReportsService } from '../accounting/reports/reports.service.js';
import { OwnerDashboardQuery } from './analytics.schemas.js';

export class AnalyticsService {
  /**
   * Helper to resolve timeframe dates in Asia/Bahrain context.
   */
  private static resolveDateRange(query: OwnerDashboardQuery): { start: Date; end: Date; startStr: string; endStr: string } {
    const now = new Date();
    let start: Date;
    let end: Date = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 23, 59, 59, 999);

    if (query.startDate && query.endDate) {
      start = new Date(`${query.startDate}T00:00:00.000Z`);
      end = new Date(`${query.endDate}T23:59:59.999Z`);
      return { start, end, startStr: query.startDate, endStr: query.endDate };
    }

    switch (query.timeframe) {
      case 'today': {
        start = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 0, 0, 0, 0);
        break;
      }
      case 'this_week': {
        const day = now.getDay(); // 0 is Sunday in Bahrain
        start = new Date(now.getFullYear(), now.getMonth(), now.getDate() - day, 0, 0, 0, 0);
        break;
      }
      case 'this_month': {
        start = new Date(now.getFullYear(), now.getMonth(), 1, 0, 0, 0, 0);
        break;
      }
      case 'this_year': {
        start = new Date(now.getFullYear(), 0, 1, 0, 0, 0, 0);
        break;
      }
      case 'all_time':
      default: {
        start = new Date('2020-01-01T00:00:00.000Z');
        break;
      }
    }

    const startStr = start.toISOString().split('T')[0];
    const endStr = end.toISOString().split('T')[0];

    return { start, end, startStr, endStr };
  }

  /**
   * Executive Owner Dashboard Analytics:
   * Consolidates P&L financial metrics, real-time liquidity, retail sales velocity,
   * payment distribution, and inventory health in a single high-speed call.
   */
  static async getOwnerDashboard(companyId: string, query: OwnerDashboardQuery) {
    const { start, end, startStr, endStr } = this.resolveDateRange(query);

    // 1. Financial Performance from General Ledger
    const pnl = await ReportsService.getProfitAndLoss(companyId, startStr, endStr);

    // 2. Liquidity & Working Capital Balances (as of today)
    const liquidityAccounts = await rawPrisma.account.findMany({
      where: {
        companyId,
        code: { in: ['1010', '1020', '1030', '1200', '1300', '2010', '2100'] },
      },
      include: {
        journalLines: {
          where: {
            journalEntry: {
              companyId,
              status: { in: ['POSTED', 'REVERSED'] },
            },
          },
        },
      },
    });

    const getNetBalance = (code: string) => {
      const acc = liquidityAccounts.find((a) => a.code === code);
      if (!acc) return new Decimal(0);

      let d = new Decimal(0);
      let c = new Decimal(0);
      for (const line of acc.journalLines) {
        d = d.add(new Decimal(line.debit.toString()));
        c = c.add(new Decimal(line.credit.toString()));
      }

      return acc.normalBalance === 'DEBIT' ? d.sub(c) : c.sub(d);
    };

    const cashOnHand = BHDDecimal.roundBHD(getNetBalance('1010'));
    const bankBalance = BHDDecimal.roundBHD(getNetBalance('1020'));
    const pettyCash = BHDDecimal.roundBHD(getNetBalance('1030'));
    const totalLiquidity = cashOnHand.add(bankBalance).add(pettyCash);

    const accountsReceivable = BHDDecimal.roundBHD(getNetBalance('1200'));
    const inventoryValuation = BHDDecimal.roundBHD(getNetBalance('1300'));
    const accountsPayable = BHDDecimal.roundBHD(getNetBalance('2010'));
    const vatPayable = BHDDecimal.roundBHD(getNetBalance('2100'));

    // 3. Retail POS Sales Statistics
    const salesInPeriod = await rawPrisma.sale.findMany({
      where: {
        companyId,
        status: 'COMPLETED',
        createdAt: { gte: start, lte: end },
      },
      include: {
        payments: true,
      },
    });

    let totalSalesGross = new Decimal(0);
    const paymentBreakdown: Record<string, { count: number; total: number }> = {
      CASH: { count: 0, total: 0 },
      CARD: { count: 0, total: 0 },
      BENEFIT_PAY: { count: 0, total: 0 },
    };

    for (const sale of salesInPeriod) {
      totalSalesGross = totalSalesGross.add(new Decimal(sale.total.toString()));

      for (const p of sale.payments) {
        const method = p.paymentMethod;
        const amt = new Decimal(p.amount.toString()).toNumber();
        if (!paymentBreakdown[method]) {
          paymentBreakdown[method] = { count: 0, total: 0 };
        }
        paymentBreakdown[method].count += 1;
        paymentBreakdown[method].total = new Decimal(paymentBreakdown[method].total).add(amt).toNumber();
      }
    }

    const salesCount = salesInPeriod.length;
    const averageOrderValue = salesCount > 0
      ? BHDDecimal.roundBHD(totalSalesGross.div(salesCount)).toNumber()
      : 0;

    // 4. Top Selling Products (combining POS Sales + B2B Invoices)
    const [topSaleLines, topInvoiceLines] = await Promise.all([
      rawPrisma.saleLine.groupBy({
        by: ['productId'],
        where: {
          sale: {
            companyId,
            status: 'COMPLETED',
            createdAt: { gte: start, lte: end },
          },
        },
        _sum: {
          quantity: true,
          lineTotal: true,
        },
      }),
      rawPrisma.invoiceLine.groupBy({
        by: ['productId'],
        where: {
          productId: { not: null },
          invoice: {
            companyId,
            saleId: null,
            status: { in: ['ISSUED', 'PAID'] },
            createdAt: { gte: start, lte: end },
          },
        },
        _sum: {
          quantity: true,
          lineTotal: true,
        },
      }),
    ]);

    const productStats = new Map<string, { qty: number; rev: number }>();
    for (const line of topSaleLines) {
      if (!line.productId) continue;
      const cur = productStats.get(line.productId) || { qty: 0, rev: 0 };
      cur.qty += Number(line._sum.quantity || 0);
      cur.rev += Number(line._sum.lineTotal || 0);
      productStats.set(line.productId, cur);
    }
    for (const line of topInvoiceLines) {
      if (!line.productId) continue;
      const cur = productStats.get(line.productId) || { qty: 0, rev: 0 };
      cur.qty += Number(line._sum.quantity || 0);
      cur.rev += Number(line._sum.lineTotal || 0);
      productStats.set(line.productId, cur);
    }

    const sortedProductEntries = Array.from(productStats.entries())
      .sort((a, b) => b[1].rev - a[1].rev)
      .slice(0, 5);

    const productIds = sortedProductEntries.map(([pid]) => pid);
    const productInfo = await rawPrisma.product.findMany({
      where: { id: { in: productIds }, companyId },
      select: { id: true, name: true, sku: true },
    });
    const productMap = new Map(productInfo.map((p) => [p.id, p]));

    const topSellingProducts = sortedProductEntries.map(([pid, stats]) => {
      const prod = productMap.get(pid);
      return {
        productId: pid,
        name: prod?.name || 'Unknown Item',
        sku: prod?.sku || 'N/A',
        quantitySold: stats.qty,
        totalRevenue: stats.rev,
      };
    });

    // 5. Inventory Health
    const lowStockCount = await rawPrisma.product.count({
      where: {
        companyId,
        isActive: true,
        stockQuantity: { lte: rawPrisma.product.fields.reorderThreshold },
      },
    });

    return {
      timeframe: query.timeframe,
      period: {
        startDate: startStr,
        endDate: endStr,
      },
      financialSummary: {
        grossRevenue: pnl.revenue.total,
        costOfGoodsSold: pnl.costOfGoodsSold.total,
        grossProfit: pnl.grossProfit,
        grossMarginPercentage: pnl.grossMarginPercentage,
        operatingExpenses: pnl.operatingExpenses.total,
        netProfit: pnl.netProfit,
        netProfitMarginPercentage: pnl.netProfitMarginPercentage,
      },
      liquidity: {
        cashOnHand: cashOnHand.toNumber(),
        bankBalance: bankBalance.toNumber(),
        pettyCash: pettyCash.toNumber(),
        totalCashLiquidity: totalLiquidity.toNumber(),
        accountsReceivable: accountsReceivable.toNumber(),
        accountsPayable: accountsPayable.toNumber(),
        vatPayable: vatPayable.toNumber(),
        inventoryValuation: inventoryValuation.toNumber(),
      },
      salesMetrics: {
        salesCount,
        grossSales: totalSalesGross.toNumber(),
        averageOrderValue,
        paymentBreakdown,
      },
      topSellingProducts,
      inventoryAlerts: {
        lowStockItemsCount: lowStockCount,
      },
    };
  }
}
