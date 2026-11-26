import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { z } from 'zod';
import { LegalService } from './legal.service.js';
import { authenticate } from '../rbac/rbac.guard.js';

const acceptTermsSchema = z.object({
  version: z.string().min(1),
});

export const legalRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // Public terms metadata
  app.get(
    '/terms',
    {
      schema: {
        description: 'Get current Terms of Service metadata, effective date, and legal summary',
        tags: ['Legal & Compliance'],
      },
    },
    async (_request, reply) => {
      const terms = LegalService.getTerms();
      return reply.send(terms);
    }
  );

  // Authenticated user acceptance status
  app.get(
    '/status',
    {
      preHandler: [authenticate],
      schema: {
        description: 'Get current Terms of Service acceptance status for authenticated user',
        tags: ['Legal & Compliance'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const userId = request.tenantContext!.userId;
      const status = await LegalService.getStatus(userId);
      return reply.send(status);
    }
  );

  // Accept Terms of Service
  app.post(
    '/terms/accept',
    {
      preHandler: [authenticate],
      schema: {
        description: 'Record authenticated user acceptance of current Terms of Service',
        tags: ['Legal & Compliance'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['version'],
          properties: {
            version: { type: 'string', example: '1.2.1' },
          },
        },
      },
    },
    async (request, reply) => {
      const body = acceptTermsSchema.parse(request.body);
      const userId = request.tenantContext!.userId;
      const ipAddress = request.ip;
      const userAgent = request.headers['user-agent'];

      const result = await LegalService.acceptTerms({
        userId,
        version: body.version,
        ipAddress,
        userAgent,
      });

      return reply.send(result);
    }
  );
};
