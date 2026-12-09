import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { authenticate, requireAnyPermission } from '../rbac/rbac.guard.js';
import { AgingService } from './aging.service.js';

export const agingRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Receivables Aging Summary
  app.get(
    '/aging/receivables',
    {
      preHandler: [authenticate, requireAnyPermission('sales.view', 'invoicing.view', 'accounting.reports.view')],
      schema: {
        description: 'Get historical Accounts Receivable aging summary across 5 overdue buckets',
        tags: ['Aging Reports'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            asOfDate: { type: 'string' },
            partyId: { type: 'string', format: 'uuid' },
            branchId: { type: 'string' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = request.query as { asOfDate?: string; partyId?: string; branchId?: string };
      const result = await AgingService.getReceivablesAging(companyId, query);
      return reply.send(result);
    }
  );

  // 2. Receivables Aging Drill-Down for Specific Party
  app.get(
    '/aging/receivables/:partyId',
    {
      preHandler: [authenticate, requireAnyPermission('sales.view', 'invoicing.view', 'accounting.reports.view')],
      schema: {
        description: 'Get invoice-level receivables aging breakdown and unapplied credits for a Party',
        tags: ['Aging Reports'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { partyId } = request.params as { partyId: string };
      const query = request.query as { asOfDate?: string; branchId?: string };
      const result = await AgingService.getReceivablesAging(companyId, {
        ...query,
        partyId,
      });
      return reply.send(result);
    }
  );

  // 3. Payables Aging Summary
  app.get(
    '/aging/payables',
    {
      preHandler: [authenticate, requireAnyPermission('purchases.view', 'accounting.reports.view')],
      schema: {
        description: 'Get historical Accounts Payable aging summary across 5 overdue buckets',
        tags: ['Aging Reports'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            asOfDate: { type: 'string' },
            partyId: { type: 'string', format: 'uuid' },
            branchId: { type: 'string' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = request.query as { asOfDate?: string; partyId?: string; branchId?: string };
      const result = await AgingService.getPayablesAging(companyId, query);
      return reply.send(result);
    }
  );

  // 4. Payables Aging Drill-Down for Specific Party
  app.get(
    '/aging/payables/:partyId',
    {
      preHandler: [authenticate, requireAnyPermission('purchases.view', 'accounting.reports.view')],
      schema: {
        description: 'Get bill-level payables aging breakdown and unapplied advances for a Party',
        tags: ['Aging Reports'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { partyId } = request.params as { partyId: string };
      const query = request.query as { asOfDate?: string; branchId?: string };
      const result = await AgingService.getPayablesAging(companyId, {
        ...query,
        partyId,
      });
      return reply.send(result);
    }
  );
};
