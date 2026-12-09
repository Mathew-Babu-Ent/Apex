import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { AuthService } from './auth.service.js';
import {
  registerCompanySchema,
  loginSchema,
  setupMfaSchema,
  mfaVerifySchema,
  updateUserProfileSchema,
  updateCompanySettingsSchema,
} from './auth.schemas.js';
import { authenticate, requirePermissions } from '../rbac/rbac.guard.js';
import {
  createRateLimiter,
  enforceCriticalClientLock,
} from '../../core/security/security.middleware.js';
import { ForbiddenError } from '../../core/errors/app.error.js';

const loginRateLimiter = createRateLimiter({ keyPrefix: 'auth-login', maxRequests: 30, windowMs: 60_000 });
const registerRateLimiter = createRateLimiter({ keyPrefix: 'auth-register', maxRequests: 15, windowMs: 60_000 });
const mfaRateLimiter = createRateLimiter({ keyPrefix: 'auth-mfa', maxRequests: 15, windowMs: 60_000 });
const refreshRateLimiter = createRateLimiter({ keyPrefix: 'auth-refresh', maxRequests: 30, windowMs: 60_000 });

const TOKEN_EXPIRY = process.env.JWT_EXPIRES_IN || '90d';

export const authRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // Register Company & Owner
  app.post(
    '/register-company',
    {
      preHandler: [registerRateLimiter, enforceCriticalClientLock],
      schema: {
        description: 'Register a new company and primary owner account',
        tags: ['Authentication'],
        body: {
          type: 'object',
          required: ['companyName', 'ownerFullName', 'ownerEmail', 'ownerPassword'],
          properties: {
            companyName: { type: 'string', example: 'Manama Specialty Cafe W.L.L.' },
            legalName: { type: 'string', example: 'Manama Specialty Cafe W.L.L.' },
            crNumber: { type: 'string', example: '109283-1' },
            vatNumber: { type: 'string', example: '200019283700002' },
            ownerFullName: { type: 'string', example: 'Tariq Al-Mansoor' },
            ownerEmail: { type: 'string', example: 'tariq@manama-cafe.bh' },
            ownerPassword: { type: 'string', example: 'SecurePassword2026!' },
            ownerPhone: { type: 'string', example: '+973 39123456' },
          },
        },
      },
    },
    async (request, reply) => {
      // Option A: public self-registration is disabled by default; tenants are provisioned by Platform Admin after payment/approval.
      if (process.env.ALLOW_PUBLIC_REGISTRATION !== 'true') {
        throw new ForbiddenError(
          'Public company registration is disabled. Please request access on the Apex website and redeem your activation invite.'
        );
      }

      const validated = registerCompanySchema.parse(request.body);
      const result = await AuthService.registerCompany(validated);

      // Generate JWT for immediate onboarding (90-day desktop lifecycle)
      const token = app.jwt.sign(
        {
          userId: result.user.id,
          email: result.user.email,
          companyId: result.company.id,
        },
        { expiresIn: TOKEN_EXPIRY }
      );

      return reply.status(201).send({
        ...result,
        token,
      });
    }
  );

  // Login
  app.post(
    '/login',
    {
      preHandler: [loginRateLimiter, enforceCriticalClientLock],
      schema: {
        description: 'Authenticate user with email and password, returning JWT token and permissions',
        tags: ['Authentication'],
        body: {
          type: 'object',
          required: ['email', 'password'],
          properties: {
            email: { type: 'string', example: 'owner@apex.bh' },
            password: { type: 'string', example: 'Apex2026Secure!' },
            companyId: { type: 'string', format: 'uuid' },
            totpCode: { type: 'string', example: '123456' },
          },
        },
      },
    },
    async (request, reply) => {
      const validated = loginSchema.parse(request.body);
      const result = await AuthService.login(validated);

      if (result.requiresCompanySelection) {
        return reply.status(200).send(result);
      }

      // Generate JWT with company context (90-day desktop lifecycle)
      const token = app.jwt.sign(
        {
          userId: result.user!.id,
          email: result.user!.email,
          companyId: result.company!.id,
        },
        { expiresIn: TOKEN_EXPIRY }
      );

      return reply.send({
        ...result,
        token,
      });
    }
  );

  // Refresh Token
  app.post(
    '/refresh',
    {
      preHandler: [refreshRateLimiter, authenticate],
      schema: {
        description: 'Refresh and issue a new JWT session token for active user and company',
        tags: ['Authentication'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const ctx = request.tenantContext!;
      const token = app.jwt.sign(
        {
          userId: ctx.userId,
          email: ctx.email,
          companyId: ctx.companyId,
        },
        { expiresIn: TOKEN_EXPIRY }
      );
      return reply.send({
        token,
        context: ctx,
      });
    }
  );

  // Current User Profile
  app.get(
    '/me',
    {
      preHandler: [authenticate],
      schema: {
        description: 'Get current authenticated user, company context, and permission keys',
        tags: ['Authentication'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      return reply.send({
        context: request.tenantContext,
        roles: request.tenantContext?.roles ?? [],
        permissions: request.tenantContext?.permissions ?? [],
      });
    }
  );

  // Update Current User Profile
  app.patch(
    '/me',
    {
      preHandler: [authenticate],
      schema: {
        description: 'Update personal user profile (full name, phone)',
        tags: ['Authentication'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          properties: {
            fullName: { type: 'string', example: 'Tariq Al-Mansoor' },
            phone: { type: 'string', example: '+973 39123456' },
          },
        },
      },
    },
    async (request, reply) => {
      const userId = request.tenantContext!.userId;
      const validated = updateUserProfileSchema.parse(request.body);
      const result = await AuthService.updateProfile(userId, validated);
      return reply.send(result);
    }
  );

  // Get Company Settings
  app.get(
    '/company',
    {
      preHandler: [authenticate, requirePermissions('company.view')],
      schema: {
        description: 'Get company profile and invoice settings',
        tags: ['Company & Settings'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const result = await AuthService.getCompanySettings(companyId);
      return reply.send(result);
    }
  );

  // Update Company Settings (Owner/Admin)
  app.patch(
    '/company',
    {
      preHandler: [authenticate, requirePermissions('company.settings')],
      schema: {
        description: 'Update company legal parameters, address, and invoice customizer settings',
        tags: ['Company & Settings'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          properties: {
            name: { type: 'string' },
            legalName: { type: 'string' },
            crNumber: { type: 'string' },
            vatNumber: { type: 'string' },
            address: { type: 'string' },
            timezone: { type: 'string' },
            fiscalYearStartMonth: { type: 'integer', minimum: 1, maximum: 12 },
            fiscalYearStartDay: { type: 'integer', minimum: 1, maximum: 31 },
            skuPrefix: { type: 'string' },
            invoiceSettings: { type: 'object' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = updateCompanySettingsSchema.parse(request.body);
      const result = await AuthService.updateCompanySettings(companyId, validated);
      return reply.send(result);
    }
  );

  // Setup TOTP MFA
  app.post(
    '/mfa/setup',
    {
      preHandler: [authenticate, mfaRateLimiter],
      schema: {
        description: 'Initiate TOTP Multi-Factor Authentication setup (requires currentTotpCode if MFA is already active)',
        tags: ['Authentication'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const userId = request.tenantContext!.userId;
      const validated = setupMfaSchema.parse(request.body ?? {});
      const result = await AuthService.setupMfa(userId, validated.currentTotpCode);
      return reply.send(result);
    }
  );

  // Verify and Enable MFA
  app.post(
    '/mfa/verify',
    {
      preHandler: [authenticate, mfaRateLimiter],
      schema: {
        description: 'Verify 6-digit TOTP code and activate MFA',
        tags: ['Authentication'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['token'],
          properties: {
            token: { type: 'string', example: '123456' },
          },
        },
      },
    },
    async (request, reply) => {
      const validated = mfaVerifySchema.parse(request.body);
      const userId = request.tenantContext!.userId;
      const result = await AuthService.verifyMfa(userId, validated.token);
      return reply.send(result);
    }
  );
};
