import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { AdminService } from './admin.service.js';
import {
  adminLoginSchema,
  adminMfaSetupSchema,
  adminMfaVerifySchema,
  provisionTenantSchema,
  updateOnboardingRequestSchema,
  updateTenantStatusSchema,
} from './admin.schemas.js';
import { ReleasesService } from '../releases/releases.service.js';
import { createReleaseSchema } from '../releases/releases.schemas.js';
import {
  createRateLimiter,
  requirePlatformAdmin,
} from '../../core/security/security.middleware.js';
import { ForbiddenError } from '../../core/errors/app.error.js';

const adminLoginRateLimiter = createRateLimiter({
  keyPrefix: 'platform-admin-login',
  maxRequests: 15,
  windowMs: 60_000,
});

const adminRateLimiter = createRateLimiter({
  keyPrefix: 'platform-admin',
  maxRequests: 60,
  windowMs: 60_000,
});

export const adminRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // Public Super-Admin Login (isolated outside requirePlatformAdmin scope)
  app.post(
    '/auth/login',
    {
      preHandler: [adminLoginRateLimiter],
      schema: {
        description: 'Authenticate Platform Super-Admin (returns short-lived 8h Admin JWT)',
        tags: ['SaaS Super Admin'],
        body: {
          type: 'object',
          required: ['email', 'password'],
          properties: {
            email: { type: 'string' },
            password: { type: 'string' },
            totpCode: { type: 'string' },
          },
        },
      },
    },
    async (request, reply) => {
      const validated = adminLoginSchema.parse(request.body);
      const result = await AdminService.loginAdmin(validated);
      return reply.send(result);
    }
  );

  // Encapsulated Protected Scope: enforces fail-closed Platform Admin auth on every admin & release route
  app.register(async (protectedAdmin) => {
    protectedAdmin.addHook('preHandler', adminRateLimiter);
    protectedAdmin.addHook('preHandler', requirePlatformAdmin);

    protectedAdmin.get(
      '/auth/me',
      {
        schema: {
          description: 'Get current authenticated Platform Super-Admin profile',
          tags: ['SaaS Super Admin'],
          security: [{ bearerAuth: [] }],
        },
      },
      async (request, reply) => {
        if (request.platformAdmin?.authType !== 'jwt') {
          return reply.send({ admin: request.platformAdmin });
        }
        const admin = await AdminService.getAdminProfile(request.platformAdmin.id);
        return reply.send({ admin });
      }
    );

    protectedAdmin.post(
      '/auth/mfa/setup',
      {
        schema: {
          description: 'Setup or rotate TOTP MFA for authenticated Platform Super-Admin',
          tags: ['SaaS Super Admin'],
          security: [{ bearerAuth: [] }],
        },
      },
      async (request, reply) => {
        if (request.platformAdmin?.authType !== 'jwt') {
          throw new ForbiddenError('MFA management requires an interactive Super-Admin session.');
        }
        const validated = adminMfaSetupSchema.parse(request.body ?? {});
        const result = await AdminService.setupAdminMfa(
          request.platformAdmin.id,
          validated.currentTotpCode
        );
        return reply.send(result);
      }
    );

    protectedAdmin.post(
      '/auth/mfa/verify',
      {
        schema: {
          description: 'Verify and enable 6-digit TOTP MFA for Platform Super-Admin',
          tags: ['SaaS Super Admin'],
          security: [{ bearerAuth: [] }],
        },
      },
      async (request, reply) => {
        if (request.platformAdmin?.authType !== 'jwt') {
          throw new ForbiddenError('MFA management requires an interactive Super-Admin session.');
        }
        const validated = adminMfaVerifySchema.parse(request.body);
        const result = await AdminService.verifyAdminMfa(request.platformAdmin.id, validated.token);
        return reply.send(result);
      }
    );

    // 1. Get Software Owner Platform Overview KPIs
    protectedAdmin.get(
      '/overview',
      {
        schema: {
          description: 'Software Owner SaaS Platform Executive Overview (MRR, Total Tenants, Sales Volume)',
          tags: ['SaaS Super Admin'],
          security: [{ bearerAuth: [] }],
          response: {
            200: {
              type: 'object',
              properties: {
                overview: { type: 'object', additionalProperties: true },
              },
            },
          },
        },
      },
      async (_request, reply) => {
        const overview = await AdminService.getOverviewMetrics();
        return reply.send({ overview });
      }
    );

    // 2. List all customer tenant companies
    protectedAdmin.get(
      '/tenants',
      {
        schema: {
          description: 'Get all customer tenant companies with usage, limits, and subscription details',
          tags: ['SaaS Super Admin'],
          security: [{ bearerAuth: [] }],
          response: {
            200: {
              type: 'object',
              properties: {
                tenants: { type: 'array', items: { type: 'object', additionalProperties: true } },
              },
            },
          },
        },
      },
      async (_request, reply) => {
        const tenants = await AdminService.listTenants();
        return reply.send({ tenants });
      }
    );

    // 3. Update customer tenant status (Suspend / Activate)
    protectedAdmin.patch(
      '/tenants/:id/status',
      {
        schema: {
          description: 'Suspend or reactivate a customer tenant company',
          tags: ['SaaS Super Admin'],
          security: [{ bearerAuth: [] }],
          params: {
            type: 'object',
            properties: {
              id: { type: 'string' },
            },
            required: ['id'],
          },
          body: {
            type: 'object',
            required: ['status'],
            properties: {
              status: { type: 'string', enum: ['ACTIVE', 'TRIAL', 'PAST_DUE', 'SUSPENDED', 'CANCELLED'] },
              reason: { type: 'string' },
            },
          },
        },
      },
      async (request, reply) => {
        const { id } = request.params as { id: string };
        const body = updateTenantStatusSchema.parse(request.body);
        const result = await AdminService.updateTenantStatus(id, body.status, body.reason);
        return reply.send({ success: true, result });
      }
    );

    // 4. Delete demo seed data from the database
    protectedAdmin.post(
      '/system/purge-demo-data',
      {
        schema: {
          description: 'Purge demo companies and sample users from the database',
          tags: ['SaaS Super Admin'],
          security: [{ bearerAuth: [] }],
          response: {
            200: {
              type: 'object',
              properties: {
                success: { type: 'boolean' },
                result: { type: 'object', additionalProperties: true },
              },
            },
          },
        },
      },
      async (_request, reply) => {
        const result = await AdminService.purgeDemoData();
        return reply.send({ success: true, result });
      }
    );

    // 5. List desktop/client software releases
    protectedAdmin.get(
      '/releases',
      {
        schema: {
          description: 'List published application versions and 3-day critical lock schedules',
          tags: ['SaaS Super Admin', 'Releases & Auto-Update'],
          security: [{ bearerAuth: [] }],
        },
      },
      async (request, reply) => {
        const { platform } = request.query as { platform?: string };
        const releases = await ReleasesService.listReleases(platform);
        return reply.send({ releases });
      }
    );

    // 6. Publish a signed software update (from CI or Admin Panel)
    protectedAdmin.post(
      '/releases',
      {
        schema: {
          description: 'Publish a new client release (sets 72h critical lock deadline if severity=CRITICAL)',
          tags: ['SaaS Super Admin', 'Releases & Auto-Update'],
          security: [{ bearerAuth: [] }],
        },
      },
      async (request, reply) => {
        const validated = createReleaseSchema.parse(request.body);
        const publishedById =
          request.platformAdmin?.authType === 'jwt' ? request.platformAdmin.id : undefined;
        const result = await ReleasesService.publishRelease(validated, publishedById);
        return reply.status(201).send(result);
      }
    );

    // 7. Deactivate a critical/broken release cleanly for emergency rollback
    protectedAdmin.patch(
      '/releases/:id/status',
      {
        schema: {
          description: 'Activate or deactivate a release manifest (used for rollback)',
          tags: ['SaaS Super Admin', 'Releases & Auto-Update'],
          security: [{ bearerAuth: [] }],
        },
      },
      async (request, reply) => {
        const { id } = request.params as { id: string };
        const { isActive } = (request.body as { isActive?: boolean }) || {};
        const release = await ReleasesService.setReleaseActiveStatus(id, Boolean(isActive));
        return reply.send({ release });
      }
    );

    // 8. Provision a new paid/approved tenant workspace + single-use Owner activation invite (Option A)
    protectedAdmin.post(
      '/tenants',
      {
        schema: {
          description: 'Provision a new customer company and generate an Owner activation invite token',
          tags: ['SaaS Super Admin'],
          security: [{ bearerAuth: [] }],
        },
      },
      async (request, reply) => {
        const validated = provisionTenantSchema.parse(request.body);
        const result = await AdminService.provisionTenantWithInvite(validated);
        return reply.status(201).send(result);
      }
    );

    // 9. List onboarding requests submitted from the public website
    protectedAdmin.get(
      '/onboarding-requests',
      {
        schema: {
          description: 'List customer onboarding requests submitted from the public website',
          tags: ['SaaS Super Admin'],
          security: [{ bearerAuth: [] }],
        },
      },
      async (_request, reply) => {
        const requests = await AdminService.listOnboardingRequests();
        return reply.send({ requests });
      }
    );

    // 10. Reject or reopen an onboarding request
    protectedAdmin.patch(
      '/onboarding-requests/:id',
      {
        schema: {
          description: 'Update onboarding request status (REJECTED or PENDING)',
          tags: ['SaaS Super Admin'],
          security: [{ bearerAuth: [] }],
        },
      },
      async (request, reply) => {
        const { id } = request.params as { id: string };
        const validated = updateOnboardingRequestSchema.parse(request.body);
        const updated = await AdminService.updateOnboardingRequestStatus(id, validated.status);
        return reply.send({ request: updated });
      }
    );
  });
};
