import crypto from 'node:crypto';
import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { z } from 'zod';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { createRateLimiter } from '../../core/security/security.middleware.js';

const onboardingRequestRateLimiter = createRateLimiter({
  keyPrefix: 'public-onboarding-request',
  maxRequests: 10,
  windowMs: 60_000,
});

const createOnboardingRequestSchema = z
  .object({
    companyName: z.string().trim().min(2, 'Business name is required').max(160),
    crNumber: z.string().trim().max(64).optional(),
    vatNumber: z.string().trim().max(64).optional(),
    contactName: z.string().trim().min(2, 'Your name is required').max(120),
    email: z.string().trim().email('Valid email address is required').max(160),
    phone: z.string().trim().min(6, 'Phone / WhatsApp number is required').max(40),
    planId: z.enum(['plan_starter', 'plan_growth', 'plan_enterprise']).default('plan_growth'),
    billingCycle: z.enum(['MONTHLY', 'ANNUAL']).default('MONTHLY'),
    notes: z.string().trim().max(1000).optional(),
  })
  .strict();

function generateReferenceCode(): string {
  const year = new Date().getFullYear();
  const suffix = crypto.randomBytes(3).toString('hex').toUpperCase();
  return `REQ-${year}-${suffix}`;
}

/**
 * Public marketing-site endpoints (no tenant auth; strictly rate-limited & schema-validated).
 */
export const publicRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  app.post(
    '/onboarding-requests',
    {
      preHandler: [onboardingRequestRateLimiter],
      schema: {
        description: 'Submit a customer onboarding / subscription request from the public landing website',
        tags: ['Public'],
      },
    },
    async (request, reply) => {
      const validated = createOnboardingRequestSchema.parse(request.body);

      const created = await rawPrisma.onboardingRequest.create({
        data: {
          referenceCode: generateReferenceCode(),
          companyName: validated.companyName,
          crNumber: validated.crNumber || null,
          vatNumber: validated.vatNumber || null,
          contactName: validated.contactName,
          email: validated.email.toLowerCase(),
          phone: validated.phone,
          planId: validated.planId,
          billingCycle: validated.billingCycle,
          notes: validated.notes || null,
          status: 'PENDING',
        },
        select: {
          id: true,
          referenceCode: true,
          status: true,
          planId: true,
          billingCycle: true,
          createdAt: true,
        },
      });

      return reply.status(201).send({
        request: created,
        message: 'Onboarding request received. Our team will send payment instructions and your activation invite shortly.',
      });
    }
  );
};
