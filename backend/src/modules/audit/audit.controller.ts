import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { AuditService } from './audit.service.js';
import { listAuditLogsQuerySchema } from './audit.schemas.js';
import { authenticate, requireAnyPermission } from '../rbac/rbac.guard.js';

export const auditRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. List Audit Logs
  app.get(
    '/audit/logs',
    {
      preHandler: [authenticate, requireAnyPermission('company.view', 'company.settings')],
      schema: {
        description: 'List immutable audit trail events (who changed what and when)',
        tags: ['Audit & Compliance'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            action: { type: 'string', example: 'SALE_CREATED' },
            entityType: { type: 'string', example: 'Product' },
            entityId: { type: 'string', format: 'uuid' },
            userId: { type: 'string', format: 'uuid' },
            limit: { type: 'integer', default: 50 },
            offset: { type: 'integer', default: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = listAuditLogsQuerySchema.parse(request.query);
      const result = await AuditService.listLogs(companyId, query);
      return reply.send(result);
    }
  );
};
