import 'dotenv/config';
import bcrypt from 'bcrypt';
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

/**
 * Bootstrap or update a Platform Super-Admin operator for admin-panel login.
 * Usage:
 *   PLATFORM_ADMIN_EMAIL=owner@apex.bh PLATFORM_ADMIN_PASSWORD=StrongPassword123! npm run seed:admin
 */
async function main() {
  const email = (process.env.PLATFORM_ADMIN_EMAIL || 'admin@apex.bh').trim().toLowerCase();
  const password = process.env.PLATFORM_ADMIN_PASSWORD?.trim();
  const fullName = process.env.PLATFORM_ADMIN_NAME?.trim() || 'Apex Platform Owner';

  if (!password || password.length < 12) {
    throw new Error(
      'PLATFORM_ADMIN_PASSWORD environment variable is required and must be at least 12 characters.'
    );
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
