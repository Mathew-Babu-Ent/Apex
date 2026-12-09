import fastify, { FastifyInstance } from 'fastify';
import cors from '@fastify/cors';
import helmet from '@fastify/helmet';
import fastifyJwt from '@fastify/jwt';
import swagger from '@fastify/swagger';
import swaggerUi from '@fastify/swagger-ui';
import { ZodError } from 'zod';
import { AppError } from './core/errors/app.error.js';
import { rawPrisma } from './core/database/prisma.client.js';
import {
  buildCorsOriginValidator,
  resolveJwtSecret,
} from './core/security/security.middleware.js';
import { authRoutes } from './modules/auth/auth.controller.js';
import { rbacRoutes } from './modules/rbac/rbac.controller.js';
import { membersRoutes } from './modules/members/members.controller.js';
import { accountingRoutes } from './modules/accounting/accounting.controller.js';
import { inventoryRoutes } from './modules/inventory/inventory.controller.js';
import { posRoutes } from './modules/pos/pos.controller.js';
import { invoicingRoutes } from './modules/invoicing/invoicing.controller.js';
import { reportsRoutes } from './modules/accounting/reports/reports.controller.js';
import { analyticsRoutes } from './modules/analytics/analytics.controller.js';
import { auditRoutes } from './modules/audit/audit.controller.js';
import { purchasesRoutes } from './modules/purchases/purchases.controller.js';
import { expensesRoutes } from './modules/expenses/expenses.controller.js';
import { adminRoutes } from './modules/admin/admin.controller.js';
import { releasesRoutes } from './modules/releases/releases.controller.js';
import { syncRoutes } from './modules/sync/sync.controller.js';
import { legalRoutes } from './modules/legal/legal.controller.js';
import { creditNotesRoutes } from './modules/credit-notes/credit-notes.controller.js';
import { vendorCreditsRoutes } from './modules/vendor-credits/vendor-credits.controller.js';
import { estimatesRoutes } from './modules/estimates/estimates.controller.js';
import { purchaseOrdersRoutes } from './modules/purchase-orders/purchase-orders.controller.js';
import { vouchersRoutes } from './modules/vouchers/vouchers.controller.js';
import { deliveryNotesRoutes } from './modules/delivery-notes/delivery-notes.controller.js';
import { reconciliationRoutes } from './modules/reconciliation/reconciliation.controller.js';
import { onboardingRoutes } from './modules/onboarding/onboarding.controller.js';
import { partiesRoutes } from './modules/parties/parties.controller.js';
import { agingRoutes } from './modules/aging/aging.controller.js';
import { publicRoutes } from './modules/public/public.controller.js';

export async function buildApp(): Promise<FastifyInstance> {
  const app = fastify({
    // Enforce a 1 MiB payload ceiling to mitigate large-body JSON DoS (STRIDE: DoS).
    bodyLimit: 1_048_576,
    ajv: {
      customOptions: {
        keywords: ['example'],
      },
    },
    logger: {
      transport:
        process.env.NODE_ENV === 'development'
          ? {
              target: 'pino-pretty',
              options: {
                translateTime: 'HH:MM:ss Z',
                ignore: 'pid,hostname',
              },
            }
          : undefined,
    },
  });

  // Security headers, strict CSP (compatible with Swagger UI), and CORS allowlist
  await app.register(helmet, {
    frameguard: { action: 'deny' },
    contentSecurityPolicy: {
      directives: {
        defaultSrc: ["'self'"],
        scriptSrc: ["'self'", "'unsafe-inline'"],
        styleSrc: ["'self'", "'unsafe-inline'"],
        imgSrc: ["'self'", 'data:', 'https:'],
        objectSrc: ["'none'"],
        frameAncestors: ["'none'"],
      },
    },
  });
  await app.register(cors, {
    origin: buildCorsOriginValidator(),
    credentials: true,
  });

  // JWT Authentication (fail-closed in production via resolveJwtSecret)
  await app.register(fastifyJwt, {
    secret: resolveJwtSecret(),
  });

  // Strict test-only network latency simulation for local E2E stress verification.
  if (process.env.NODE_ENV === 'test' && process.env.E2E_TEST_HARNESS === '1') {
    app.addHook('onRequest', async (request) => {
      if (request.url === '/health') return;
      const rawDelay =
        (request.headers['x-e2e-delay-ms'] as string | undefined) ??
        process.env.E2E_TEST_LATENCY_MS ??
        '0';
      const delayMs = Math.min(Math.max(parseInt(rawDelay, 10) || 0, 0), 10000);
      if (delayMs > 0) {
        await new Promise((resolve) => setTimeout(resolve, delayMs));
      }
    });
  }

  // Interactive Swagger/OpenAPI Documentation (disabled in production unless explicitly opted in)
  const exposeApiDocs = process.env.NODE_ENV !== 'production' || process.env.ENABLE_API_DOCS === 'true';
  if (exposeApiDocs) {
    await app.register(swagger, {
      openapi: {
        info: {
          title: 'Apex Financial OS & POS API',
          description: 'Comprehensive REST API documentation for Apex POS, Accounting, Inventory & Financial Engine',
          version: '1.2.2',
        },
        servers: [
          {
            url: 'http://localhost:3000',
            description: 'Local Development Server',
          },
        ],
        components: {
          securitySchemes: {
            bearerAuth: {
              type: 'http',
              scheme: 'bearer',
              bearerFormat: 'JWT',
            },
          },
        },
      },
    });

    await app.register(swaggerUi, {
      routePrefix: '/docs',
      uiConfig: {
        docExpansion: 'list',
        deepLinking: true,
      },
    });
  }

  // Global Error Handler (RFC 7807 compliant JSON)
  app.setErrorHandler((error: any, request, reply) => {
    if (error instanceof AppError) {
      return reply.status(error.statusCode).send({
        status: error.statusCode,
        code: error.code,
        message: error.message,
        details: error.details ?? null,
      });
    }

    // Zod Request Validation Error (return actionable 400 instead of 500 Internal Server Error)
    if (error instanceof ZodError) {
      return reply.status(400).send({
        status: 400,
        code: 'VALIDATION_ERROR',
        message: error.errors[0]?.message || 'Validation failed.',
        details: error.errors,
      });
    }

    // Fastify / Ajv Schema Validation Error
    if (error?.validation) {
      return reply.status(400).send({
        status: 400,
        code: 'VALIDATION_ERROR',
        message: error.message,
        details: error.validation,
      });
    }

    // Preserve Fastify framework 4xx errors (e.g. FST_ERR_CTP_*, 413 bodyLimit) instead of masking as 500
    if (typeof error?.statusCode === 'number' && error.statusCode >= 400 && error.statusCode < 500) {
      return reply.status(error.statusCode).send({
        status: error.statusCode,
        code: error.code || 'BAD_REQUEST',
        message: error.message || 'Bad request.',
      });
    }

    request.log.error(error);
    return reply.status(500).send({
      status: 500,
      code: 'INTERNAL_SERVER_ERROR',
      message: 'An unexpected internal error occurred.',
    });
  });

  // Register API Modules (v1)
  await app.register(authRoutes, { prefix: '/api/v1/auth' });
  await app.register(rbacRoutes, { prefix: '/api/v1' });
  await app.register(membersRoutes, { prefix: '/api/v1/members' });
  await app.register(accountingRoutes, { prefix: '/api/v1/accounting' });
  await app.register(inventoryRoutes, { prefix: '/api/v1' });
  await app.register(posRoutes, { prefix: '/api/v1/pos' });
  await app.register(invoicingRoutes, { prefix: '/api/v1' });
  await app.register(estimatesRoutes, { prefix: '/api/v1' });
  await app.register(deliveryNotesRoutes, { prefix: '/api/v1' });
  await app.register(creditNotesRoutes, { prefix: '/api/v1' });
  await app.register(purchasesRoutes, { prefix: '/api/v1' });
  await app.register(purchaseOrdersRoutes, { prefix: '/api/v1' });
  await app.register(vendorCreditsRoutes, { prefix: '/api/v1' });
  await app.register(vouchersRoutes, { prefix: '/api/v1' });
  await app.register(reconciliationRoutes, { prefix: '/api/v1' });
  await app.register(expensesRoutes, { prefix: '/api/v1' });
  await app.register(reportsRoutes, { prefix: '/api/v1/accounting/reports' });
  await app.register(analyticsRoutes, { prefix: '/api/v1/analytics' });
  await app.register(auditRoutes, { prefix: '/api/v1' });
  await app.register(adminRoutes, { prefix: '/api/v1/admin' });
  await app.register(releasesRoutes, { prefix: '/api/v1/releases' });
  await app.register(syncRoutes, { prefix: '/api/v1/sync' });
  await app.register(legalRoutes, { prefix: '/api/v1/legal' });
  await app.register(onboardingRoutes, { prefix: '/api/v1/onboarding' });
  await app.register(partiesRoutes, { prefix: '/api/v1' });
  await app.register(agingRoutes, { prefix: '/api/v1' });
  await app.register(publicRoutes, { prefix: '/api/v1/public' });

  // Healthcheck Route with Live DB Probe
  app.get(
    '/health',
    {
      schema: {
        description: 'Healthcheck endpoint verifying database and server readiness',
        tags: ['System'],
        response: {
          200: {
            type: 'object',
            properties: {
              status: { type: 'string' },
              uptime: { type: 'number' },
              timestamp: { type: 'string' },
              database: {
                type: 'object',
                properties: {
                  status: { type: 'string' },
                  latencyMs: { type: 'number' },
                },
              },
            },
          },
        },
      },
    },
    async (_request, reply) => {
      const start = Date.now();
      let dbStatus = 'connected';
      let latency = 0;

      try {
        await rawPrisma.$queryRawUnsafe('SELECT 1');
        latency = Date.now() - start;
      } catch {
        dbStatus = 'disconnected';
      }

      return reply.send({
        status: dbStatus === 'connected' ? 'ok' : 'degraded',
        uptime: process.uptime(),
        timestamp: new Date().toISOString(),
        database: {
          status: dbStatus,
          latencyMs: latency,
        },
      });
    }
  );

  return app;
}
