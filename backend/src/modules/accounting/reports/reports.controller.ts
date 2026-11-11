import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { ReportsService } from './reports.service.js';
import {
  trialBalanceQuerySchema,
  generalLedgerQuerySchema,
  profitAndLossQuerySchema,
  balanceSheetQuerySchema,
} from './reports.schemas.js';
import { authenticate, requirePermissions } from '../../rbac/rbac.guard.js';

export const reportsRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Trial Balance
  app.get(
    '/trial-balance',
    {
      preHandler: [authenticate, requirePermissions('accounting.reports.view')],
      schema: {
        description: 'Generate Trial Balance report verifying sum of debits equals sum of credits',
        tags: ['Financial Reports'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            asOfDate: { type: 'string', example: '2026-12-31' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = trialBalanceQuerySchema.parse(request.query);
      const report = await ReportsService.getTrialBalance(companyId, query.asOfDate);
      return reply.send({ report });
    }
  );

  // 2. General Ledger
  app.get(
    '/general-ledger',
    {
      preHandler: [authenticate, requirePermissions('accounting.reports.view')],
      schema: {
        description: 'Generate transaction-level General Ledger report with running balances',
        tags: ['Financial Reports'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            accountId: { type: 'string', format: 'uuid' },
            accountCode: { type: 'string', example: '1010' },
            startDate: { type: 'string', example: '2026-01-01' },
            endDate: { type: 'string', example: '2026-12-31' },
            limit: { type: 'integer', default: 100 },
            offset: { type: 'integer', default: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = generalLedgerQuerySchema.parse(request.query);
      const report = await ReportsService.getGeneralLedger(companyId, query);
      return reply.send({ report });
    }
  );

  // 3. Profit & Loss (Income Statement)
  app.get(
    '/profit-and-loss',
    {
      preHandler: [authenticate, requirePermissions('accounting.reports.view')],
      schema: {
        description: 'Generate Profit & Loss Statement (Revenue, COGS, Gross Profit, Operating Expenses, Net Profit)',
        tags: ['Financial Reports'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            startDate: { type: 'string', example: '2026-01-01' },
            endDate: { type: 'string', example: '2026-12-31' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = profitAndLossQuerySchema.parse(request.query);
      const report = await ReportsService.getProfitAndLoss(companyId, query.startDate, query.endDate);
      return reply.send({ report });
    }
  );

  // 4. Balance Sheet
  app.get(
    '/balance-sheet',
    {
      preHandler: [authenticate, requirePermissions('accounting.reports.view')],
      schema: {
        description: 'Generate Balance Sheet statement (Assets = Liabilities + Equity)',
        tags: ['Financial Reports'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            asOfDate: { type: 'string', example: '2026-12-31' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = balanceSheetQuerySchema.parse(request.query);
      const report = await ReportsService.getBalanceSheet(companyId, query.asOfDate);
      return reply.send({ report });
    }
  );
};
