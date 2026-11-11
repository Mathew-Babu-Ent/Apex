import { PrismaClient } from '@prisma/client';
import { loadBackendEnv, resolvePrismaDatasourceUrl } from '../src/core/config/env.js';

loadBackendEnv();
const datasourceUrl = resolvePrismaDatasourceUrl(process.env.DATABASE_URL);
const prisma = new PrismaClient(
  datasourceUrl ? { datasources: { db: { url: datasourceUrl } } } : undefined
);

async function main() {
  console.log('🧹 Purging demo data from Apex Backend database...');

  // 1. Find demo companies or all companies
  const demoCompanies = await prisma.company.findMany({
    where: {
      OR: [
        { id: '00000000-0000-0000-0000-000000000001' },
        { crNumber: '109283-1' },
        { name: { contains: 'Apex Retail' } },
        { name: { contains: 'Demo' } },
      ],
    },
  });

  console.log(`Found ${demoCompanies.length} demo company/companies to delete.`);

  for (const comp of demoCompanies) {
    console.log(`Deleting demo company: ${comp.name} (${comp.id})...`);
    await prisma.company.delete({
      where: { id: comp.id },
    });
  }

  // 2. Delete demo users (owner@apex.bh, cashier@apex.bh, accountant@audit.bh)
  const demoUsers = await prisma.user.deleteMany({
    where: {
      email: {
        in: ['owner@apex.bh', 'cashier@apex.bh', 'accountant@audit.bh', 'demo@apex.bh'],
      },
    },
  });
  console.log(`Deleted ${demoUsers.count} demo user account(s).`);

  // 3. Verify clean state
  const remainingCompanies = await prisma.company.count();
  const remainingUsers = await prisma.user.count();
  const permissionsCount = await prisma.permission.count();

  console.log('✨ Backend database clean summary:');
  console.log(`• Companies: ${remainingCompanies}`);
  console.log(`• Users: ${remainingUsers}`);
  console.log(`• System Permissions preserved: ${permissionsCount}`);
  console.log('✅ Demo data successfully removed!');
}

main()
  .catch((e) => {
    console.error('❌ Error cleaning demo data:', e.message);
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
