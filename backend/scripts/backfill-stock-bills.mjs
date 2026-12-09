import 'dotenv/config';
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

async function main() {
  const movs = await prisma.stockMovement.findMany({
    where: {
      movementType: 'PURCHASE_RECEIPT',
      totalCost: { gt: 0 },
      OR: [
        { referenceId: null },
        { NOT: { referenceId: { startsWith: 'BILL-' } } },
      ],
    },
    include: { product: true },
  });

  console.log('Found movements to backfill:', movs.length);
  let created = 0;

  for (const m of movs) {
    if (m.journalEntryId) {
      const existingBill = await prisma.purchaseBill.findFirst({
        where: { companyId: m.companyId, journalEntryId: m.journalEntryId },
      });
      if (existingBill) {
        await prisma.stockMovement.update({
          where: { id: m.id },
          data: { referenceId: existingBill.billNumber },
        });
        continue;
      }
    }

    await prisma.$transaction(async (tx) => {
      let supId = m.supplierId;
      if (!supId) {
        const defSup = await tx.supplier.findFirst({
          where: { companyId: m.companyId, name: 'General Stock Supplier' },
        });
        if (defSup) {
          supId = defSup.id;
        } else {
          const s = await tx.supplier.create({
            data: {
              companyId: m.companyId,
              name: 'General Stock Supplier',
              contactPerson: 'Walk-in / Direct Purchase',
            },
          });
          supId = s.id;
        }
      }

      const movDate = m.movementDate ? new Date(m.movementDate) : new Date();
      const yr = movDate.getFullYear();
      const seq = await tx.documentSequence.upsert({
        where: {
          companyId_docType_year: {
            companyId: m.companyId,
            docType: 'PURCHASE_BILL',
            year: yr,
          },
        },
        create: {
          companyId: m.companyId,
          docType: 'PURCHASE_BILL',
          year: yr,
          currentValue: 1,
        },
        update: { currentValue: { increment: 1 } },
      });

      const billNumber = `BILL-${yr}-${String(seq.currentValue).padStart(4, '0')}`;
      const total = Number(m.totalCost);
      const paid = Number(m.cashAmount) + Number(m.bankAmount);
      const credit = Number(m.creditAmount);
      const isPaid = credit <= 0 && (paid >= total || m.paymentMethod !== 'CREDIT');
      const effectivePaid = isPaid && paid === 0 ? total : paid;
      const paySrc =
        m.paymentMethod === 'CREDIT'
          ? 'CREDIT'
          : m.paymentMethod === 'BANK'
            ? 'BANK'
            : 'CASH';

      const bill = await tx.purchaseBill.create({
        data: {
          companyId: m.companyId,
          billNumber,
          supplierId: supId,
          billDate: movDate,
          dueDate: isPaid
            ? movDate
            : new Date(movDate.getTime() + 30 * 86400000),
          subtotal: total,
          taxAmount: 0,
          totalAmount: total,
          paidAmount: effectivePaid,
          status: isPaid ? 'PAID' : 'PENDING',
          paymentSource: paySrc,
          journalEntryId: m.journalEntryId,
          createdById: m.createdById,
          notes: `Backfilled from Stock Movement (${m.referenceId || m.product.sku})`,
          items: {
            create: [
              {
                productId: m.productId,
                description: `${m.product.name} (${m.product.sku})`,
                quantity: Number(m.quantity),
                unitCost: Number(m.costPerUnit),
                taxRate: 0,
                taxAmount: 0,
                lineTotal: total,
              },
            ],
          },
        },
      });

      await tx.stockMovement.update({
        where: { id: m.id },
        data: { referenceId: bill.billNumber, supplierId: supId },
      });
      created++;
    });
  }

  console.log('Backfilled bills created:', created);
  await prisma.$disconnect();
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
