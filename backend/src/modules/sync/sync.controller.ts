import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { SyncService } from './sync.service.js';
import { pushSyncSchema, pullSyncQuerySchema } from './sync.schemas.js';
import { authenticate } from '../rbac/rbac.guard.js';

export const syncRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Push Offline Mutations to Cloud
  app.post(
    '/push',
    {
      preHandler: [authenticate],
      schema: {
        description: 'Synchronize offline desktop mutations with cloud backend',
        tags: ['Offline Sync'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = pushSyncSchema.parse(request.body);
      const result = await SyncService.push(companyId, userId, validated);
      return reply.status(200).send(result);
    }
  );

  // 2. Pull Cloud Updates to Local Desktop
  app.get(
    '/pull',
    {
      preHandler: [authenticate],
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
