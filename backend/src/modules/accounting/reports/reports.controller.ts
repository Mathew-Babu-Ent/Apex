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
        description:
          'Generate Trial Balance report (As-Of Date or Date Range with Opening, Movement & Closing) verifying sum of debits equals sum of credits',
        tags: ['Financial Reports'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            mode: { type: 'string', enum: ['AS_OF', 'RANGE'], default: 'AS_OF' },
            asOfDate: { type: 'string', example: '2026-12-31' },
            startDate: { type: 'string', example: '2026-01-01' },
            endDate: { type: 'string', example: '2026-12-31' },
            compareAsOfDate: { type: 'string', example: '2025-12-31' },
            accountFilter: {
              type: 'string',
              enum: ['ALL', 'WITH_TRANSACTIONS', 'NON_ZERO'],
              default: 'ALL',
            },
            groupIds: { type: 'string', description: 'Comma-separated AccountGroup UUIDs' },
            accountIds: { type: 'string', description: 'Comma-separated Account UUIDs' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = trialBalanceQuerySchema.parse(request.query);
      const report = await ReportsService.getTrialBalance(companyId, query);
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
        description:
          'Generate Profit & Loss Statement supporting Accrual/Cash basis, AccountGroup hierarchy, and Period Comparisons',
        tags: ['Financial Reports'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            startDate: { type: 'string', example: '2026-01-01' },
            endDate: { type: 'string', example: '2026-12-31' },
            basis: { type: 'string', enum: ['ACCRUAL', 'CASH'], default: 'ACCRUAL' },
            compareStartDate: { type: 'string', example: '2025-01-01' },
            compareEndDate: { type: 'string', example: '2025-12-31' },
            accountFilter: {
              type: 'string',
              enum: ['ALL', 'WITH_TRANSACTIONS', 'NON_ZERO'],
              default: 'ALL',
            },
            groupIds: { type: 'string', description: 'Comma-separated AccountGroup UUIDs' },
            accountIds: { type: 'string', description: 'Comma-separated Account UUIDs' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = profitAndLossQuerySchema.parse(request.query);
      const report = await ReportsService.getProfitAndLoss(companyId, query);
      return reply.send({ report });
    }
  );

  // 4. Balance Sheet
  app.get(
    '/balance-sheet',
    {
      preHandler: [authenticate, requirePermissions('accounting.reports.view')],
      schema: {
        description:
          'Generate Balance Sheet statement (Assets = Liabilities + Equity) with AccountGroup hierarchy and As-Of comparisons',
        tags: ['Financial Reports'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            asOfDate: { type: 'string', example: '2026-12-31' },
            compareAsOfDate: { type: 'string', example: '2025-12-31' },
            accountFilter: {
              type: 'string',
              enum: ['ALL', 'WITH_TRANSACTIONS', 'NON_ZERO'],
              default: 'ALL',
            },
            groupIds: { type: 'string', description: 'Comma-separated AccountGroup UUIDs' },
            accountIds: { type: 'string', description: 'Comma-separated Account UUIDs' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = balanceSheetQuerySchema.parse(request.query);
      const report = await ReportsService.getBalanceSheet(companyId, query);
      return reply.send({ report });
    }
  );
};
