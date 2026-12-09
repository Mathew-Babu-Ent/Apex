import { PrismaClient } from '@prisma/client';
import Decimal from 'decimal.js';

const prisma = new PrismaClient();

const ROOT_GROUPS = [
  { name: 'Assets', code: 'GRP-1000', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 10 },
  { name: 'Liabilities', code: 'GRP-2000', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 20 },
  { name: 'Equity', code: 'GRP-3000', rootType: 'EQUITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 30 },
  { name: 'Income', code: 'GRP-4000', rootType: 'INCOME', normalBalance: 'CREDIT', reportType: 'PROFIT_LOSS', sortOrder: 40 },
  { name: 'Expenses', code: 'GRP-5000', rootType: 'EXPENSE', normalBalance: 'DEBIT', reportType: 'PROFIT_LOSS', sortOrder: 50 },
];

const SUB_GROUPS = [
  { parent: 'Assets', name: 'Current Assets', code: 'GRP-1100', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 11 },
  { parent: 'Current Assets', name: 'Cash & Cash Equivalents', code: 'GRP-1110', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 12 },
  { parent: 'Current Assets', name: 'Bank Accounts', code: 'GRP-1120', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 13 },
  { parent: 'Current Assets', name: 'Accounts Receivable Sub-Ledger', code: 'GRP-1200', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 14 },
  { parent: 'Current Assets', name: 'Inventory', code: 'GRP-1300', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 15 },
  { parent: 'Assets', name: 'Non-Current Assets', code: 'GRP-1500', rootType: 'ASSET', normalBalance: 'DEBIT', reportType: 'BALANCE_SHEET', sortOrder: 16 },
  { parent: 'Liabilities', name: 'Current Liabilities', code: 'GRP-2100', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 21 },
  { parent: 'Current Liabilities', name: 'Accounts Payable Sub-Ledger', code: 'GRP-2010', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 22 },
  { parent: 'Current Liabilities', name: 'Duties & Taxes', code: 'GRP-2200', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 23 },
  { parent: 'Liabilities', name: 'Non-Current Liabilities', code: 'GRP-2500', rootType: 'LIABILITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 24 },
  { parent: 'Equity', name: 'Owner Capital', code: 'GRP-3100', rootType: 'EQUITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 31 },
  { parent: 'Equity', name: 'Retained Earnings', code: 'GRP-3200', rootType: 'EQUITY', normalBalance: 'CREDIT', reportType: 'BALANCE_SHEET', sortOrder: 32 },
  { parent: 'Income', name: 'Direct Income', code: 'GRP-4100', rootType: 'INCOME', normalBalance: 'CREDIT', reportType: 'PROFIT_LOSS', sortOrder: 41 },
  { parent: 'Income', name: 'Indirect Income', code: 'GRP-4200', rootType: 'INCOME', normalBalance: 'CREDIT', reportType: 'PROFIT_LOSS', sortOrder: 42 },
  { parent: 'Expenses', name: 'Direct Expenses (COGS)', code: 'GRP-5100', rootType: 'EXPENSE', normalBalance: 'DEBIT', reportType: 'PROFIT_LOSS', sortOrder: 51 },
  { parent: 'Expenses', name: 'Operating / Indirect Expenses', code: 'GRP-6000', rootType: 'EXPENSE', normalBalance: 'DEBIT', reportType: 'PROFIT_LOSS', sortOrder: 52 },
];

const ACCOUNT_CODE_GROUP_MAP = {
  '1010': 'Cash & Cash Equivalents',
  '1030': 'Cash & Cash Equivalents',
  '1020': 'Bank Accounts',
  '1200': 'Accounts Receivable Sub-Ledger',
  '1300': 'Inventory',
  '2010': 'Accounts Payable Sub-Ledger',
  '2100': 'Duties & Taxes',
  '2110': 'Duties & Taxes',
  '3010': 'Owner Capital',
  '3020': 'Retained Earnings',
  '3090': 'Owner Capital',
  '4010': 'Direct Income',
  '4020': 'Direct Income',
  '5010': 'Direct Expenses (COGS)',
  '5020': 'Direct Expenses (COGS)',
};

const CATEGORY_FALLBACK = {
  ASSET: 'Current Assets',
  LIABILITY: 'Current Liabilities',
  EQUITY: 'Owner Capital',
  REVENUE: 'Direct Income',
  EXPENSE: 'Operating / Indirect Expenses',
};

function normPhone(p) {
  return (p || '').replace(/[\s\-()+]/g, '').replace(/^00/, '').trim();
}

async function seedGroupsAndMapAccounts(tx, companyId) {
  const byName = new Map();
  const existing = await tx.accountGroup.findMany({ where: { companyId } });
  for (const g of existing) byName.set(g.name, g);

  for (const def of ROOT_GROUPS) {
    if (!byName.has(def.name)) {
      const created = await tx.accountGroup.create({
        data: { companyId, ...def, parentGroupId: null, isSystem: true, isActive: true },
      });
      byName.set(def.name, created);
    }
  }

  for (const def of SUB_GROUPS) {
    if (!byName.has(def.name)) {
      const parent = byName.get(def.parent);
      const created = await tx.accountGroup.create({
        data: {
          companyId,
          name: def.name,
          code: def.code,
          rootType: def.rootType,
          normalBalance: def.normalBalance,
          reportType: def.reportType,
          sortOrder: def.sortOrder,
          parentGroupId: parent?.id ?? null,
          isSystem: true,
          isActive: true,
        },
      });
      byName.set(def.name, created);
    }
  }

  const accounts = await tx.account.findMany({ where: { companyId } });
  const idsByGroup = new Map();
  let mappedCount = 0;
  for (const acc of accounts) {
    if (acc.groupId) continue;
    const targetName = ACCOUNT_CODE_GROUP_MAP[acc.code] ?? CATEGORY_FALLBACK[acc.category];
    const targetGroup = targetName ? byName.get(targetName) : null;
    if (targetGroup) {
      if (!idsByGroup.has(targetGroup.id)) idsByGroup.set(targetGroup.id, []);
      idsByGroup.get(targetGroup.id).push(acc.id);
      mappedCount++;
    }
  }
  for (const [groupId, accIds] of idsByGroup.entries()) {
    await tx.account.updateMany({ where: { id: { in: accIds } }, data: { groupId } });
  }
  return { byName, mappedCount };
}

async function ensurePartyLedgerInTx(tx, companyId, party, ledgerType, controlAcc, groupId) {
  let ledger = await tx.partyLedger.findFirst({
    where: { companyId, partyId: party.id, ledgerType },
  });
  if (!ledger) {
    const count = await tx.partyLedger.count({ where: { companyId, ledgerType } });
    const prefix = ledgerType === 'CUSTOMER' ? 'AR' : 'AP';
    ledger = await tx.partyLedger.create({
      data: {
        companyId,
        partyId: party.id,
        ledgerType,
        controlAccountId: controlAcc.id,
        groupId: groupId ?? controlAcc.groupId ?? null,
        code: `${prefix}-${(count + 1).toString().padStart(4, '0')}`,
        name: `${party.name} (${ledgerType === 'CUSTOMER' ? 'Receivable' : 'Payable'})`,
        isActive: party.isActive,
      },
    });
  }
  return ledger;
}

async function migrateCompany(company) {
  // Fast check: skip if groups, parties, lines are already migrated (safe incremental resumption)
  const [grpCnt, unlinkedCust, unlinkedSup, unlinkedLines] = await Promise.all([
    prisma.accountGroup.count({ where: { companyId: company.id } }),
    prisma.customer.count({ where: { companyId: company.id, partyId: null } }),
    prisma.supplier.count({ where: { companyId: company.id, partyId: null } }),
    prisma.journalLine.count({
      where: {
        partyId: null,
        account: { companyId: company.id, code: { in: ['1200', '2010'] } },
      },
    }),
  ]);
  const unmappedAccs = await prisma.account.count({ where: { companyId: company.id, groupId: null } });
  if (grpCnt >= 21 && unmappedAccs === 0 && unlinkedCust === 0 && unlinkedSup === 0 && unlinkedLines === 0) {
    return { company: company.name, skippedAlreadyMigrated: true };
  }

  return prisma.$transaction(async (tx) => {
    const { byName, mappedCount } = await seedGroupsAndMapAccounts(tx, company.id);
    const arControl = await tx.account.findFirst({ where: { companyId: company.id, code: '1200' } });
    const apControl = await tx.account.findFirst({ where: { companyId: company.id, code: '2010' } });
    const arGroup = byName.get('Accounts Receivable Sub-Ledger');
    const apGroup = byName.get('Accounts Payable Sub-Ledger');

    const customers = await tx.customer.findMany({ where: { companyId: company.id }, orderBy: { createdAt: 'asc' } });
    const suppliers = await tx.supplier.findMany({ where: { companyId: company.id }, orderBy: { createdAt: 'asc' } });

    const customerPartyByCustomerId = new Map();
    const supplierPartyBySupplierId = new Map();
    const customerLedgerByPartyId = new Map();
    const supplierLedgerByPartyId = new Map();

    let partiesCreated = 0;
    let mergedDualParties = 0;

    // 1. Migrate Customers (including CORPORATE, TAB, and legacy payablesBalance)
    for (const c of customers) {
      let party = c.partyId ? await tx.party.findUnique({ where: { id: c.partyId } }) : null;
      if (!party) {
        const candidates = await tx.party.findMany({ where: { companyId: company.id } });
        party =
          candidates.find(
            (p) =>
              (c.crNumber && p.crNumber && p.crNumber.trim().toLowerCase() === c.crNumber.trim().toLowerCase()) ||
              (c.vatNumber && p.vatNumber && p.vatNumber.trim().toLowerCase() === c.vatNumber.trim().toLowerCase()) ||
              (c.email && p.email && p.email.trim().toLowerCase() === c.email.trim().toLowerCase()) ||
              (normPhone(c.phone).length >= 6 && normPhone(p.phone) === normPhone(c.phone)) ||
              p.name.trim().toLowerCase() === c.name.trim().toLowerCase()
          ) ?? null;
      }

      if (!party) {
        party = await tx.party.create({
          data: {
            companyId: company.id,
            name: c.name,
            partyType: c.category === 'CORPORATE' ? 'COMPANY' : 'INDIVIDUAL',
            email: c.email,
            phone: c.phone,
            crNumber: c.crNumber,
            vatNumber: c.vatNumber,
            address: c.address,
            notes: c.notes,
            isActive: c.isActive,
          },
        });
        partiesCreated++;
      }

      if (c.partyId !== party.id) {
        await tx.customer.update({ where: { id: c.id }, data: { partyId: party.id } });
      }

      await tx.customerProfile.upsert({
        where: { partyId: party.id },
        update: { allowTab: c.category === 'TAB' },
        create: {
          partyId: party.id,
          companyId: company.id,
          creditLimit: 0,
          paymentTerms: 'Net 30',
          allowCredit: true,
          allowTab: c.category === 'TAB',
        },
      });

      if (arControl) {
        const arLedger = await ensurePartyLedgerInTx(tx, company.id, party, 'CUSTOMER', arControl, arGroup?.id);
        customerLedgerByPartyId.set(party.id, arLedger);
      }

      const hasLegacyPayable = Number(c.payablesBalance ?? 0) > 0;
      const hasCustPayableJe = await tx.journalEntry.count({
        where: {
          companyId: company.id,
          referenceId: c.id,
          referenceType: { in: ['CUSTOMER_PAYABLE', 'CUSTOMER_PAYABLE_SETTLED'] },
        },
      });
      if (hasLegacyPayable || hasCustPayableJe > 0) {
        await tx.supplierProfile.upsert({
          where: { partyId: party.id },
          update: {},
          create: { partyId: party.id, companyId: company.id, paymentTerms: 'Net 30' },
        });
        if (apControl) {
          const apLedger = await ensurePartyLedgerInTx(tx, company.id, party, 'SUPPLIER', apControl, apGroup?.id);
          supplierLedgerByPartyId.set(party.id, apLedger);
        }
      }

      customerPartyByCustomerId.set(c.id, party.id);
    }

    // 2. Migrate Suppliers & deduplicate matching existing Customer Parties
    for (const s of suppliers) {
      let party = s.partyId ? await tx.party.findUnique({ where: { id: s.partyId } }) : null;
      if (!party) {
        const candidates = await tx.party.findMany({ where: { companyId: company.id } });
        party =
          candidates.find(
            (p) =>
              (s.crNumber && p.crNumber && p.crNumber.trim().toLowerCase() === s.crNumber.trim().toLowerCase()) ||
              (s.vatNumber && p.vatNumber && p.vatNumber.trim().toLowerCase() === s.vatNumber.trim().toLowerCase()) ||
              (s.email && p.email && p.email.trim().toLowerCase() === s.email.trim().toLowerCase()) ||
              (normPhone(s.phone).length >= 6 && normPhone(p.phone) === normPhone(s.phone)) ||
              p.name.trim().toLowerCase() === s.name.trim().toLowerCase()
          ) ?? null;

        if (party) {
          const hasCustProf = await tx.customerProfile.findUnique({ where: { partyId: party.id } });
          if (hasCustProf) mergedDualParties++;
        }
      }

      if (!party) {
        party = await tx.party.create({
          data: {
            companyId: company.id,
            name: s.name,
            partyType: 'COMPANY',
            email: s.email,
            phone: s.phone,
            crNumber: s.crNumber,
            vatNumber: s.vatNumber,
            address: s.address,
            notes: s.notes,
            isActive: s.isActive,
          },
        });
        partiesCreated++;
      }

      if (s.partyId !== party.id) {
        await tx.supplier.update({ where: { id: s.id }, data: { partyId: party.id } });
      }

      await tx.supplierProfile.upsert({
        where: { partyId: party.id },
        update: {},
        create: { partyId: party.id, companyId: company.id, paymentTerms: 'Net 30' },
      });

      if (apControl) {
        const apLedger = await ensurePartyLedgerInTx(tx, company.id, party, 'SUPPLIER', apControl, apGroup?.id);
        supplierLedgerByPartyId.set(party.id, apLedger);
      }

      supplierPartyBySupplierId.set(s.id, party.id);
    }

    // 3. Backfill historical JournalLine.partyId + JournalLine.partyLedgerId on 1200/2010
    let journalLinesLinked = 0;
    const unlinkedLines = await tx.journalLine.findMany({
      where: {
        partyId: null,
        account: { companyId: company.id, code: { in: ['1200', '2010'] } },
      },
      include: {
        account: { select: { code: true } },
        journalEntry: { select: { id: true, referenceType: true, referenceId: true } },
      },
    });

    if (unlinkedLines.length > 0) {
      const [allInv, allCn, allRv, allSales, allBills, allVc, allPv] = await Promise.all([
        tx.invoice.findMany({ where: { companyId: company.id }, select: { id: true, customerId: true } }),
        tx.creditNote.findMany({ where: { companyId: company.id }, select: { id: true, customerId: true, invoiceId: true } }),
        tx.receiptVoucher.findMany({ where: { companyId: company.id }, select: { id: true, journalEntryId: true, customerId: true, invoiceId: true } }),
        tx.sale.findMany({ where: { companyId: company.id }, select: { id: true, customerId: true } }),
        tx.purchaseBill.findMany({ where: { companyId: company.id }, select: { id: true, journalEntryId: true, supplierId: true } }),
        tx.vendorCredit.findMany({ where: { companyId: company.id }, select: { id: true, supplierId: true } }),
        tx.paymentVoucher.findMany({ where: { companyId: company.id }, select: { id: true, journalEntryId: true, supplierId: true, billId: true } }),
      ]);

      const invMap = new Map(allInv.map((x) => [x.id, x]));
      const cnMap = new Map(allCn.map((x) => [x.id, x]));
      const rvByJe = new Map(allRv.filter((x) => x.journalEntryId).map((x) => [x.journalEntryId, x]));
      const saleMap = new Map(allSales.map((x) => [x.id, x]));
      const billMap = new Map(allBills.map((x) => [x.id, x]));
      const billByJe = new Map(allBills.filter((x) => x.journalEntryId).map((x) => [x.journalEntryId, x]));
      const vcMap = new Map(allVc.map((x) => [x.id, x]));
      const pvByJe = new Map(allPv.filter((x) => x.journalEntryId).map((x) => [x.journalEntryId, x]));

      const lineUpdatesByTarget = new Map();
      for (const line of unlinkedLines) {
        const refType = line.journalEntry.referenceType;
        const refId = line.journalEntry.referenceId;
        let partyId = null;

        if (line.account.code === '1200') {
          let cid = null;
          if (refId && invMap.has(refId)) cid = invMap.get(refId).customerId;
          else if (refId && cnMap.has(refId)) {
            const cn = cnMap.get(refId);
            cid = cn.customerId ?? (cn.invoiceId ? invMap.get(cn.invoiceId)?.customerId : null);
          } else if (rvByJe.has(line.journalEntry.id)) {
            const rv = rvByJe.get(line.journalEntry.id);
            cid = rv.customerId ?? (rv.invoiceId ? invMap.get(rv.invoiceId)?.customerId : null);
          } else if (refId && saleMap.has(refId)) {
            cid = saleMap.get(refId).customerId;
          } else if (refId && (refType === 'CUSTOMER_TAB' || refType === 'CUSTOMER_TAB_PAYMENT' || refType === 'CUSTOMER_PAYABLE')) {
            cid = customerPartyByCustomerId.has(refId) ? refId : invMap.get(refId)?.customerId ?? null;
          }
          if (cid && customerPartyByCustomerId.has(cid)) {
            partyId = customerPartyByCustomerId.get(cid);
          }
          if (partyId && customerLedgerByPartyId.has(partyId)) {
            const partyLedgerId = customerLedgerByPartyId.get(partyId).id;
            const k = `${partyId}::${partyLedgerId}`;
            if (!lineUpdatesByTarget.has(k)) lineUpdatesByTarget.set(k, { partyId, partyLedgerId, ids: [] });
            lineUpdatesByTarget.get(k).ids.push(line.id);
            journalLinesLinked++;
          }
        } else if (line.account.code === '2010') {
          let sid = null;
          if (refId && billMap.has(refId)) sid = billMap.get(refId).supplierId;
          else if (billByJe.has(line.journalEntry.id)) sid = billByJe.get(line.journalEntry.id).supplierId;
          else if (refId && vcMap.has(refId)) sid = vcMap.get(refId).supplierId;
          else if (pvByJe.has(line.journalEntry.id)) {
            const pv = pvByJe.get(line.journalEntry.id);
            sid = pv.supplierId ?? (pv.billId ? billMap.get(pv.billId)?.supplierId : null);
          } else if (refId && (refType === 'CUSTOMER_PAYABLE' || refType === 'CUSTOMER_PAYABLE_SETTLED')) {
            partyId = customerPartyByCustomerId.get(refId) ?? null;
          }
          if (!partyId && sid && supplierPartyBySupplierId.has(sid)) {
            partyId = supplierPartyBySupplierId.get(sid);
          }
          if (partyId && supplierLedgerByPartyId.has(partyId)) {
            const partyLedgerId = supplierLedgerByPartyId.get(partyId).id;
            const k = `${partyId}::${partyLedgerId}`;
            if (!lineUpdatesByTarget.has(k)) lineUpdatesByTarget.set(k, { partyId, partyLedgerId, ids: [] });
            lineUpdatesByTarget.get(k).ids.push(line.id);
            journalLinesLinked++;
          }
        }
      }
      for (const batch of lineUpdatesByTarget.values()) {
        await tx.journalLine.updateMany({
          where: { id: { in: batch.ids } },
          data: { partyId: batch.partyId, partyLedgerId: batch.partyLedgerId },
        });
      }
    }

    // 4. Backfill ReceiptAllocation & PaymentAllocation history
    let receiptAllocsCreated = 0;
    let paymentAllocsCreated = 0;

    const existingReceiptAllocs = await tx.receiptAllocation.findMany({
      where: { companyId: company.id },
      select: { invoiceId: true, receiptVoucherId: true, creditNoteId: true, amount: true },
    });
    const allocInvoiceSum = new Map();
    const allocRvSet = new Set();
    const allocCnSet = new Set();
    for (const a of existingReceiptAllocs) {
      allocInvoiceSum.set(a.invoiceId, (allocInvoiceSum.get(a.invoiceId) ?? new Decimal(0)).add(a.amount.toString()));
      if (a.receiptVoucherId) allocRvSet.add(a.receiptVoucherId);
      if (a.creditNoteId) allocCnSet.add(a.creditNoteId);
    }

    const rvs = await tx.receiptVoucher.findMany({
      where: { companyId: company.id, status: 'POSTED', invoiceId: { not: null } },
    });
    for (const rv of rvs) {
      if (allocRvSet.has(rv.id)) continue;
      await tx.receiptAllocation.create({
        data: {
          companyId: company.id,
          invoiceId: rv.invoiceId,
          receiptVoucherId: rv.id,
          journalEntryId: rv.journalEntryId,
          amount: rv.amount,
          allocationDate: rv.issueDate,
          notes: `Backfilled from Receipt Voucher ${rv.voucherNumber}`,
        },
      });
      allocInvoiceSum.set(rv.invoiceId, (allocInvoiceSum.get(rv.invoiceId) ?? new Decimal(0)).add(rv.amount.toString()));
      receiptAllocsCreated++;
    }

    const cns = await tx.creditNote.findMany({
      where: { companyId: company.id, status: { not: 'VOID' }, invoiceId: { not: null }, appliedAmount: { gt: 0 } },
    });
    for (const cn of cns) {
      if (allocCnSet.has(cn.id)) continue;
      await tx.receiptAllocation.create({
        data: {
          companyId: company.id,
          invoiceId: cn.invoiceId,
          creditNoteId: cn.id,
          journalEntryId: cn.journalEntryId,
          amount: cn.appliedAmount,
          allocationDate: cn.issueDate,
          notes: `Backfilled from Credit Note ${cn.creditNoteNumber}`,
        },
      });
      allocInvoiceSum.set(cn.invoiceId, (allocInvoiceSum.get(cn.invoiceId) ?? new Decimal(0)).add(cn.appliedAmount.toString()));
      receiptAllocsCreated++;
    }

    const creditInvoices = await tx.invoice.findMany({
      where: { companyId: company.id, status: { notIn: ['DRAFT', 'CANCELLED'] }, saleId: null },
    });
    for (const inv of creditInvoices) {
      if (!inv.customerId) continue;
      const settledOnRecord = new Decimal(inv.amountPaid.toString()).add(inv.creditedAmount.toString());
      const alreadyAlloc = allocInvoiceSum.get(inv.id) ?? new Decimal(0);
      const diff = settledOnRecord.sub(alreadyAlloc);
      if (diff.gt(0.0005)) {
        await tx.receiptAllocation.create({
          data: {
            companyId: company.id,
            invoiceId: inv.id,
            amount: diff.toFixed(3),
            allocationDate: inv.updatedAt ?? inv.issueDate,
            notes: `Backfilled direct payment on ${inv.invoiceNumber}`,
          },
        });
        receiptAllocsCreated++;
      }
    }

    const existingPayAllocs = await tx.paymentAllocation.findMany({
      where: { companyId: company.id },
      select: { purchaseBillId: true, paymentVoucherId: true, vendorCreditId: true, amount: true },
    });
    const allocBillSum = new Map();
    const allocPvSet = new Set();
    const allocVcSet = new Set();
    for (const a of existingPayAllocs) {
      allocBillSum.set(a.purchaseBillId, (allocBillSum.get(a.purchaseBillId) ?? new Decimal(0)).add(a.amount.toString()));
      if (a.paymentVoucherId) allocPvSet.add(a.paymentVoucherId);
      if (a.vendorCreditId) allocVcSet.add(a.vendorCreditId);
    }

    const pvs = await tx.paymentVoucher.findMany({
      where: { companyId: company.id, status: 'POSTED', billId: { not: null } },
    });
    for (const pv of pvs) {
      if (allocPvSet.has(pv.id)) continue;
      await tx.paymentAllocation.create({
        data: {
          companyId: company.id,
          purchaseBillId: pv.billId,
          paymentVoucherId: pv.id,
          journalEntryId: pv.journalEntryId,
          amount: pv.amount,
          allocationDate: pv.issueDate,
          notes: `Backfilled from Payment Voucher ${pv.voucherNumber}`,
        },
      });
      allocBillSum.set(pv.billId, (allocBillSum.get(pv.billId) ?? new Decimal(0)).add(pv.amount.toString()));
      paymentAllocsCreated++;
    }

    const vcs = await tx.vendorCredit.findMany({
      where: { companyId: company.id, status: { not: 'VOID' }, billId: { not: null }, appliedAmount: { gt: 0 } },
    });
    for (const vc of vcs) {
      if (allocVcSet.has(vc.id)) continue;
      await tx.paymentAllocation.create({
        data: {
          companyId: company.id,
          purchaseBillId: vc.billId,
          vendorCreditId: vc.id,
          journalEntryId: vc.journalEntryId,
          amount: vc.appliedAmount,
          allocationDate: vc.issueDate,
          notes: `Backfilled from Vendor Credit ${vc.creditNumber}`,
        },
      });
      allocBillSum.set(vc.billId, (allocBillSum.get(vc.billId) ?? new Decimal(0)).add(vc.appliedAmount.toString()));
      paymentAllocsCreated++;
    }

    const creditBills = await tx.purchaseBill.findMany({
      where: { companyId: company.id, status: { notIn: ['DRAFT', 'CANCELLED'] }, paymentSource: 'CREDIT' },
    });
    for (const bill of creditBills) {
      const settledOnRecord = new Decimal(bill.paidAmount.toString()).add(bill.creditedAmount.toString());
      const alreadyAlloc = allocBillSum.get(bill.id) ?? new Decimal(0);
      const diff = settledOnRecord.sub(alreadyAlloc);
      if (diff.gt(0.0005)) {
        await tx.paymentAllocation.create({
          data: {
            companyId: company.id,
            purchaseBillId: bill.id,
            amount: diff.toFixed(3),
            allocationDate: bill.updatedAt ?? bill.billDate,
            notes: `Backfilled direct payment on ${bill.billNumber}`,
          },
        });
        paymentAllocsCreated++;
      }
    }

    return {
      company: company.name,
      mappedAccounts: mappedCount,
      partiesCreated,
      mergedDualParties,
      journalLinesLinked,
      receiptAllocsCreated,
      paymentAllocsCreated,
    };
  }, { timeout: 180000 });
}

async function main() {
  const companies = await prisma.company.findMany({ select: { id: true, name: true } });
  console.log(`Found ${companies.length} company tenant(s) to migrate.`);
  for (const company of companies) {
    const res = await migrateCompany(company);
    console.log(JSON.stringify(res));
  }
}

main()
  .catch((e) => {
    console.error('Migration failed:', e);
    process.exit(1);
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
