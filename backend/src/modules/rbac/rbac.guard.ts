import { FastifyRequest, FastifyReply } from 'fastify';
import { AppError, UnauthorizedError, ForbiddenError } from '../../core/errors/app.error.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { TenantContext } from '../../core/context/tenant.context.js';
import { CURRENT_TERMS_VERSION } from '../legal/legal.service.js';

export interface JwtPayload {
  userId: string;
  email: string;
  companyId: string;
}

declare module 'fastify' {
  interface FastifyRequest {
    tenantContext?: TenantContext;
  }
}

/**
 * Authentication Pre-Handler:
 * Verifies JWT token, validates active company membership, checks JIT expiration date,
 * and populates the TenantContext execution stack.
 */
export async function authenticate(request: FastifyRequest, _reply: FastifyReply) {
  try {
    const payload = await request.jwtVerify<JwtPayload>();

    // Fetch user membership, workspace suspension status, ToS version, and associated roles/permissions
    const membership = await rawPrisma.companyMembership.findUnique({
      where: {
        companyId_userId: {
          companyId: payload.companyId,
          userId: payload.userId,
        },
      },
      include: {
        company: { select: { status: true } },
        user: { select: { tosAcceptedVersion: true } },
        roles: {
          include: {
            role: {
              include: {
                permissions: {
                  include: {
                    permission: true,
                  },
                },
              },
            },
          },
        },
      },
    });

    if (!membership) {
      throw new ForbiddenError('You are not a member of this company.');
    }

    if (membership.company?.status === 'SUSPENDED' || membership.company?.status === 'CANCELLED') {
      throw new AppError(
        `This company workspace is ${membership.company.status.toLowerCase()}. Access denied.`,
        403,
        'COMPANY_SUSPENDED'
      );
    }

    if (membership.status !== 'ACTIVE') {
      throw new ForbiddenError(`Company membership is ${membership.status.toLowerCase()}. Access denied.`);
    }

    // JIT (Just-In-Time) Temporary Access Expiration Check
    if (membership.expiresAt && membership.expiresAt < new Date()) {
      throw new ForbiddenError(
        `Your temporary access to this company expired on ${membership.expiresAt.toISOString().split('T')[0]}. Please contact the company owner.`
      );
    }

    // Legal Terms of Service enforcement on non-auth/non-legal endpoints in production (or when opted in)
    const enforceTos = process.env.NODE_ENV === 'production' || process.env.ENFORCE_TOS_GUARD === 'true';
    const routeUrl = request.url || '';
    const isExemptRoute = routeUrl.startsWith('/api/v1/auth/') || routeUrl.startsWith('/api/v1/legal/');
    if (enforceTos && !isExemptRoute && membership.user?.tosAcceptedVersion !== CURRENT_TERMS_VERSION) {
      throw new AppError(
        `Terms of Service v${CURRENT_TERMS_VERSION} acceptance is required to access workspace endpoints.`,
        403,
        'TERMS_ACCEPTANCE_REQUIRED',
        { requiredVersion: CURRENT_TERMS_VERSION }
      );
    }

    // Aggregate roles and unique permission keys
    const roleNames: string[] = [];
    const permissionKeys = new Set<string>();

    for (const mr of membership.roles) {
      roleNames.push(mr.role.name);
      for (const rp of mr.role.permissions) {
        permissionKeys.add(rp.permission.key);
      }
    }

    const context: TenantContext = {
      companyId: payload.companyId,
      userId: payload.userId,
      email: payload.email,
      roles: roleNames,
      permissions: Array.from(permissionKeys),
    };

    request.tenantContext = context;
  } catch (err: unknown) {
    if (err instanceof ForbiddenError || err instanceof AppError) {
      throw err;
    }
    throw new UnauthorizedError('Invalid or expired authentication token.');
  }
}

/**
 * Authorization Factory:
 * Enforces that the authenticated user possesses the required permission(s).
 */
export function requirePermissions(...requiredKeys: string[]) {
  return async (request: FastifyRequest, _reply: FastifyReply) => {
    // Authenticate first if not already run
    if (!request.tenantContext) {
      await authenticate(request, _reply);
    }

    const userPermissions = new Set(request.tenantContext?.permissions || []);

    // Check if user has all required permissions
    const missingPermissions = requiredKeys.filter((key) => !userPermissions.has(key));

    if (missingPermissions.length > 0) {
      throw new ForbiddenError(
        `Access denied. You lack the required permission(s): ${missingPermissions.join(', ')}`
      );
    }
  };
}

/**
 * Authorization Factory:
 * Enforces that the authenticated user possesses AT LEAST ONE of the allowed permissions.
 */
export function requireAnyPermission(...allowedKeys: string[]) {
  return async (request: FastifyRequest, _reply: FastifyReply) => {
    if (!request.tenantContext) {
      await authenticate(request, _reply);
    }

    const userPermissions = new Set(request.tenantContext?.permissions || []);
    const hasAny = allowedKeys.some((key) => userPermissions.has(key));

    if (!hasAny) {
      throw new ForbiddenError(
        `Access denied. You require at least one of the following permissions: ${allowedKeys.join(', ')}`
      );
    }
  };
}
