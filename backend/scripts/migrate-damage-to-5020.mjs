import 'dotenv/config';
import { AccountCategory, NormalBalance, PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

async function main() {
  const companies = await prisma.company.findMany({
    select: { id: true, name: true },
  });

  let totalLinesMoved = 0;
  let totalCompaniesUpdated = 0;

  for (const company of companies) {
    const acc5010 = await prisma.account.findUnique({
      where: { companyId_code: { companyId: company.id, code: '5010' } },
    });
    if (!acc5010) continue;

    const acc5020 = await prisma.account.upsert({
      where: { companyId_code: { companyId: company.id, code: '5020' } },
      update: {},
      create: {
        companyId: company.id,
        code: '5020',
        name: 'Inventory Write-Off & Damage',
        category: AccountCategory.EXPENSE,
        normalBalance: NormalBalance.DEBIT,
        isSystem: true,
      },
    });

    const dmgMovements = await prisma.stockMovement.findMany({
      where: {
        companyId: company.id,
        OR: [
          { movementType: 'DAMAGE_LOSS' },
          { movementType: 'MANUAL_ADJUSTMENT', quantity: { lt: 0 } },
        ],
        journalEntryId: { not: null },
      },
      select: { journalEntryId: true },
    });

    const damageJeIds = Array.from(
      new Set(dmgMovements.map((m) => m.journalEntryId).filter(Boolean))
    );

    const linesToMove = await prisma.journalLine.findMany({
      where: {
        accountId: acc5010.id,
        debit: { gt: 0 },
        journalEntry: { companyId: company.id },
        OR: [
          ...(damageJeIds.length > 0 ? [{ journalEntryId: { in: damageJeIds } }] : []),
          { description: { startsWith: 'Inventory write-off / adjustment:' } },
        ],
      },
      select: { id: true, journalEntryId: true, debit: true },
    });

    if (linesToMove.length === 0) continue;

    await prisma.$transaction(async (tx) => {
      await tx.journalLine.updateMany({
        where: { id: { in: linesToMove.map((l) => l.id) } },
        data: { accountId: acc5020.id },
      });
    });

    totalCompaniesUpdated++;
    totalLinesMoved += linesToMove.length;
    console.log(
      `Company "${company.name}": moved ${linesToMove.length} damaged/write-off line(s) from 5010 to 5020.`
    );
  }

  console.log(
    `Done. Companies updated: ${totalCompaniesUpdated}, Journal lines moved to 5020: ${totalLinesMoved}`
  );
}

main()
  .catch((err) => {
    console.error('Migration failed:', err);
    process.exit(1);
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
