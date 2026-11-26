import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { SyncService } from './sync.service.js';
import { pushSyncSchema, pullSyncQuerySchema } from './sync.schemas.js';
import { authenticate, requireAnyPermission } from '../rbac/rbac.guard.js';
import { createRateLimiter } from '../../core/security/security.middleware.js';

const syncPushLimiter = createRateLimiter({ keyPrefix: 'sync-push', maxRequests: 60, windowMs: 60_000 });
const syncPullLimiter = createRateLimiter({ keyPrefix: 'sync-pull', maxRequests: 120, windowMs: 60_000 });

export const syncRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Push Offline Mutations to Cloud (RBAC checked per mutation entityType inside SyncService)
  app.post(
    '/push',
    {
      preHandler: [syncPushLimiter, authenticate],
      schema: {
        description: 'Synchronize offline desktop mutations with cloud backend',
        tags: ['Offline Sync'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const permissions = request.tenantContext!.permissions;
      const validated = pushSyncSchema.parse(request.body);
      const result = await SyncService.push(companyId, userId, validated, permissions);
      return reply.status(200).send(result);
    }
  );

  // 2. Pull Cloud Updates to Local Desktop
  app.get(
    '/pull',
    {
      preHandler: [
        syncPullLimiter,
        authenticate,
        requireAnyPermission(
          'sales.view',
          'sales.create',
          'inventory.view',
          'invoicing.view',
          'purchases.view',
          'expenses.view',
          'accounting.accounts.view',
          'accounting.journal.view'
        ),
      ],
      schema: {
        description: 'Pull incremental changes from cloud to local desktop register',
        tags: ['Offline Sync'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = pullSyncQuerySchema.parse(request.query);
      const result = await SyncService.pull(companyId, query.since, query.limit);
      return reply.status(200).send(result);
    }
  );
};
