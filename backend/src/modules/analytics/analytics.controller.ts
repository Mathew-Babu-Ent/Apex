import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { AnalyticsService } from './analytics.service.js';
import { ownerDashboardQuerySchema } from './analytics.schemas.js';
import { authenticate, requireAnyPermission } from '../rbac/rbac.guard.js';

export const analyticsRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // Owner Executive Dashboard KPIs
  app.get(
    '/owner-dashboard',
    {
      preHandler: [authenticate, requireAnyPermission('analytics.financial.view', 'accounting.reports.view')],
      schema: {
        description: 'Get consolidated executive owner dashboard metrics (P&L, liquidity, sales, payment distribution)',
        tags: ['Analytics & KPIs'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            timeframe: {
              type: 'string',
              enum: ['today', 'this_week', 'this_month', 'this_year', 'all_time'],
              default: 'this_month',
            },
            startDate: { type: 'string', example: '2026-01-01' },
            endDate: { type: 'string', example: '2026-12-31' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = ownerDashboardQuerySchema.parse(request.query);
      const dashboard = await AnalyticsService.getOwnerDashboard(companyId, query);
      return reply.send({ dashboard });
    }
  );
};
