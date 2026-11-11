import bcrypt from 'bcrypt';
import { PrismaClient } from '@prisma/client';
import { loadBackendEnv, resolvePrismaDatasourceUrl } from '../dist/core/config/env.js';

loadBackendEnv();
const datasourceUrl = resolvePrismaDatasourceUrl(process.env.DATABASE_URL);
const prisma = new PrismaClient(
  datasourceUrl ? { datasources: { db: { url: datasourceUrl } } } : undefined
);

/**
 * Bootstrap or update a Platform Super-Admin operator for admin-panel login.
 * Usage:
 *   PLATFORM_ADMIN_EMAIL=owner@apex.bh PLATFORM_ADMIN_PASSWORD=StrongPassword123! npm run seed:admin
 * Pass --if-missing in container entrypoints so restarts do not overwrite existing passwords.
 */
async function main() {
  const email = (process.env.PLATFORM_ADMIN_EMAIL || 'admin@apex.bh').trim().toLowerCase();
  const password = process.env.PLATFORM_ADMIN_PASSWORD?.trim();
  const fullName = process.env.PLATFORM_ADMIN_NAME?.trim() || 'Apex Platform Owner';
  const ifMissingOnly = process.argv.includes('--if-missing');

  if (!password || password.length < 12) {
    throw new Error(
      'PLATFORM_ADMIN_PASSWORD environment variable is required and must be at least 12 characters.'
    );
  }

  if (ifMissingOnly) {
    const existing = await prisma.platformAdmin.findUnique({
      where: { email },
      select: { id: true, email: true },
    });
    if (existing) {
      console.log(`Platform Super-Admin already exists: ${existing.email} (${existing.id})`);
      return;
    }
  }

  const passwordHash = await bcrypt.hash(password, 12);

  const admin = await prisma.platformAdmin.upsert({
    where: { email },
    update: { fullName, passwordHash, isActive: true },
    create: {
      email,
      fullName,
      passwordHash,
      isActive: true,
    },
  });

  console.log(`Platform Super-Admin ready: ${admin.email} (${admin.id})`);
  console.log('Log in via admin-panel and activate TOTP MFA immediately in Settings.');
}

main()
  .catch((err) => {
    console.error('Failed to seed Platform Admin:', err.message || err);
    process.exit(1);
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
