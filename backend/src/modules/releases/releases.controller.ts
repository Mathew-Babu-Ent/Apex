import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { createRateLimiter } from '../../core/security/security.middleware.js';
import { ReleasesService } from './releases.service.js';

const releasePollLimiter = createRateLimiter({
  keyPrefix: 'release-check',
  maxRequests: 120,
  windowMs: 60_000,
});

export const releasesRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  app.get(
    '/latest',
    {
      preHandler: [releasePollLimiter],
      schema: {
        description: 'Get latest active signed desktop/client update manifest and server UTC time',
        tags: ['Releases & Auto-Update'],
        querystring: {
          type: 'object',
          properties: {
            platform: { type: 'string', enum: ['windows', 'macos', 'web'], default: 'windows' },
            currentVersion: { type: 'string', example: '1.0.0' },
          },
        },
      },
    },
    async (request, reply) => {
      const { platform, currentVersion } = request.query as {
        platform?: string;
        currentVersion?: string;
      };
      const manifest = await ReleasesService.getLatestManifest(platform || 'windows', currentVersion);
      return reply.send(manifest);
    }
  );
};
