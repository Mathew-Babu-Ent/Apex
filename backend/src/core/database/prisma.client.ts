import { PrismaClient } from '@prisma/client';
import { TenantContextHolder } from '../context/tenant.context.js';
import { loadBackendEnv, resolvePrismaDatasourceUrl } from '../config/env.js';

loadBackendEnv();

// Base Prisma Client
const globalForPrisma = globalThis as unknown as {
  prisma: PrismaClient | undefined;
};

const datasourceUrl = resolvePrismaDatasourceUrl(process.env.DATABASE_URL);

export const rawPrisma =
  globalForPrisma.prisma ??
  new PrismaClient({
    ...(datasourceUrl ? { datasources: { db: { url: datasourceUrl } } } : {}),
    // Give cross-region / scale-to-zero Neon Postgres connections headroom beyond Prisma's 5s default.
    transactionOptions: {
      maxWait: 15_000,
      timeout: 60_000,
    },
    log: process.env.NODE_ENV === 'development' ? ['query', 'error', 'warn'] : ['error'],
  });

if (process.env.NODE_ENV !== 'production') {
  globalForPrisma.prisma = rawPrisma;
}

/**
 * Tenant-scoped Prisma Client extension that automatically validates tenant context.
 */
export const getTenantPrisma = () => {
  const companyId = TenantContextHolder.getCompanyId();

  return rawPrisma.$extends({
    query: {
      $allModels: {
        async $allOperations({ model, operation, args, query }) {
          // Verify companyId presence on create operations for tenant models
          if (operation === 'create' || operation === 'createMany') {
            const data = (args as { data?: Record<string, unknown> }).data;
            if (data && typeof data === 'object' && 'companyId' in data && !data.companyId) {
              data.companyId = companyId;
            }
          }
          return query(args);
        },
      },
    },
  });
};
