import Decimal from 'decimal.js';
import { PartyLedgerType, Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { ensureAccountGroupsAndMapAccountsInTx } from '../../core/constants/bahrain-accounts.constant.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import {
  CheckDuplicatePartyInput,
  CreatePartyInput,
  LinkPartyRoleInput,
  UpdatePartyInput,
} from './parties.schemas.js';

function normalizePhone(phone?: string | null): string {
  if (!phone) return '';
  return phone.replace(/[\s\-()+]/g, '').replace(/^00/, '').trim();
}

function normalizeCompanyName(name?: string | null): string {
  if (!name) return '';
  return name
    .toLowerCase()
    .replace(/\b(w\.?l\.?l\.?|l\.?l\.?c\.?|s\.?p\.?c\.?|b\.?s\.?c\.?|co\.?|ltd\.?|inc\.?|trading|est\.?)\b/g, ' ')
    .replace(/[^a-z0-9\u0600-\u06ff]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function diceCoefficient(a: string, b: string): number {
  if (!a || !b) return 0;
  if (a === b) return 1;
  if (a.length < 2 || b.length < 2) return 0;
  const bigrams = new Map<string, number>();
  for (let i = 0; i < a.length - 1; i++) {
    const bg = a.slice(i, i + 2);
    bigrams.set(bg, (bigrams.get(bg) ?? 0) + 1);
  }
  let hits = 0;
  for (let i = 0; i < b.length - 1; i++) {
    const bg = b.slice(i, i + 2);
    const count = bigrams.get(bg) ?? 0;
    if (count > 0) {
      hits++;
      bigrams.set(bg, count - 1);
    }
  }
  return (2 * hits) / (a.length + b.length - 2);
}

/**
 * Manages shared counterparty identities (`Party`), role profiles (`CustomerProfile`, `SupplierProfile`),
 * automatic sub-ledgers (`PartyLedger` under `1200 AR` and `2010 AP`), bridge sync with legacy
 * `Customer`/`Supplier` tables, and ledger-derived Statements of Account.
 */
export class PartiesService {
  /**
   * Ensures `PartyLedger` and legacy bridge record exist inside a transaction for requested roles.
   */
  static async syncRolesAndLedgersInTx(
    tx: Prisma.TransactionClient,
    companyId: string,
    partyId: string,
    options: {
      ensureCustomer?: boolean;
      ensureSupplier?: boolean;
      customerProfile?: {
        creditLimit?: number;
        paymentTerms?: string;
        paymentTermsDays?: number;
        allowCredit?: boolean;
        allowTab?: boolean;
      };
      supplierProfile?: {
        paymentTerms?: string;
        paymentTermsDays?: number;
      };
    }
  ) {
    const party = await tx.party.findFirst({
      where: { id: partyId, companyId },
      include: {
        customerProfile: true,
        supplierProfile: true,
        ledgers: true,
        customers: { orderBy: { createdAt: 'asc' }, take: 1 },
        suppliers: { orderBy: { createdAt: 'asc' }, take: 1 },
      },
    });
    if (!party) {
      throw new NotFoundError('Party', partyId);
    }

    const groupsByName = await ensureAccountGroupsAndMapAccountsInTx(tx, companyId);

    if (options.ensureCustomer) {
      const custTerms =
        options.customerProfile?.paymentTerms?.trim() ||
        (options.customerProfile?.paymentTermsDays !== undefined
          ? options.customerProfile.paymentTermsDays === 0
            ? 'Due on Receipt'
            : `Net ${options.customerProfile.paymentTermsDays}`
          : undefined);

      const prof = await tx.customerProfile.upsert({
        where: { partyId: party.id },
        update: {
          ...(options.customerProfile?.creditLimit !== undefined
            ? { creditLimit: BHDDecimal.roundBHD(new Decimal(options.customerProfile.creditLimit)).toFixed(3) }
            : {}),
          ...(custTerms !== undefined ? { paymentTerms: custTerms } : {}),
          ...(options.customerProfile?.allowCredit !== undefined
            ? { allowCredit: options.customerProfile.allowCredit }
            : {}),
          ...(options.customerProfile?.allowTab !== undefined
            ? { allowTab: options.customerProfile.allowTab }
            : {}),
        },
        create: {
          partyId: party.id,
          companyId,
          creditLimit: BHDDecimal.roundBHD(new Decimal(options.customerProfile?.creditLimit ?? 0)).toFixed(3),
          paymentTerms: custTerms ?? 'Net 30',
          allowCredit: options.customerProfile?.allowCredit ?? true,
          allowTab: options.customerProfile?.allowTab ?? false,
        },
      });

      const arControl = await tx.account.findFirst({ where: { companyId, code: '1200' } });
      if (!arControl) {
        throw new BadRequestError('Control account 1200 (Accounts Receivable) is missing.');
      }

      const arGroup =
        groupsByName.get('Accounts Receivable Sub-Ledger') ??
        groupsByName.get('Current Assets') ??
        null;

      const existingArLedger = party.ledgers.find((l) => l.ledgerType === 'CUSTOMER');
      if (!existingArLedger) {
        const count = await tx.partyLedger.count({ where: { companyId, ledgerType: 'CUSTOMER' } });
        const code = `AR-${(count + 1).toString().padStart(4, '0')}`;
        await tx.partyLedger.create({
          data: {
            companyId,
            partyId: party.id,
            ledgerType: 'CUSTOMER',
            controlAccountId: arControl.id,
            groupId: arGroup?.id ?? arControl.groupId ?? null,
            code,
            name: `${party.name} (Receivable)`,
            isActive: party.isActive,
          },
        });
      } else {
        await tx.partyLedger.update({
          where: { id: existingArLedger.id },
          data: { name: `${party.name} (Receivable)`, isActive: party.isActive },
        });
      }

      const legacyCategory = prof.allowTab
        ? 'TAB'
        : party.partyType === 'COMPANY'
          ? 'CORPORATE'
          : 'CUSTOMER';

      if (party.customers.length === 0) {
        await tx.customer.create({
          data: {
            companyId,
            partyId: party.id,
            name: party.name,
            category: legacyCategory,
            email: party.email,
            phone: party.phone,
            crNumber: party.crNumber,
            vatNumber: party.vatNumber,
            address: party.address,
            notes: party.notes,
            isActive: party.isActive,
          },
        });
      } else {
        await tx.customer.updateMany({
          where: { partyId: party.id, companyId },
          data: {
            name: party.name,
            category: legacyCategory,
            email: party.email,
            phone: party.phone,
            crNumber: party.crNumber,
            vatNumber: party.vatNumber,
            address: party.address,
            notes: party.notes,
            isActive: party.isActive,
          },
        });
      }
    }

    if (options.ensureSupplier) {
      const supTerms =
        options.supplierProfile?.paymentTerms?.trim() ||
        (options.supplierProfile?.paymentTermsDays !== undefined
          ? options.supplierProfile.paymentTermsDays === 0
            ? 'Due on Receipt'
            : `Net ${options.supplierProfile.paymentTermsDays}`
          : undefined);

      await tx.supplierProfile.upsert({
        where: { partyId: party.id },
        update: {
          ...(supTerms !== undefined ? { paymentTerms: supTerms } : {}),
        },
        create: {
          partyId: party.id,
          companyId,
          paymentTerms: supTerms ?? 'Net 30',
        },
      });

      const apControl = await tx.account.findFirst({ where: { companyId, code: '2010' } });
      if (!apControl) {
        throw new BadRequestError('Control account 2010 (Accounts Payable) is missing.');
      }

      const apGroup =
        groupsByName.get('Accounts Payable Sub-Ledger') ??
        groupsByName.get('Current Liabilities') ??
        null;

      const existingApLedger = party.ledgers.find((l) => l.ledgerType === 'SUPPLIER');
      if (!existingApLedger) {
        const count = await tx.partyLedger.count({ where: { companyId, ledgerType: 'SUPPLIER' } });
        const code = `AP-${(count + 1).toString().padStart(4, '0')}`;
        await tx.partyLedger.create({
          data: {
            companyId,
            partyId: party.id,
            ledgerType: 'SUPPLIER',
            controlAccountId: apControl.id,
            groupId: apGroup?.id ?? apControl.groupId ?? null,
            code,
            name: `${party.name} (Payable)`,
            isActive: party.isActive,
          },
        });
      } else {
        await tx.partyLedger.update({
          where: { id: existingApLedger.id },
          data: { name: `${party.name} (Payable)`, isActive: party.isActive },
        });
      }

      if (party.suppliers.length === 0) {
        await tx.supplier.create({
          data: {
            companyId,
            partyId: party.id,
            name: party.name,
            email: party.email,
            phone: party.phone,
            crNumber: party.crNumber,
            vatNumber: party.vatNumber,
            address: party.address,
            notes: party.notes,
            isActive: party.isActive,
          },
        });
      } else {
        await tx.supplier.updateMany({
          where: { partyId: party.id, companyId },
          data: {
            name: party.name,
            email: party.email,
            phone: party.phone,
            crNumber: party.crNumber,
            vatNumber: party.vatNumber,
            address: party.address,
            notes: party.notes,
            isActive: party.isActive,
          },
        });
      }
    }
  }

  /**
   * Ensures a Party + CustomerProfile + CustomerLedger exist for a legacy `Customer` record,
   * returning `{ partyId, partyLedgerId }` for atomic transaction posting.
   */
  static async ensurePartyForCustomerIdInTx(
    tx: Prisma.TransactionClient,
    companyId: string,
    customerId: string
  ): Promise<{ partyId: string; partyLedgerId: string; customerName: string }> {
    const customer = await tx.customer.findFirst({
      where: { id: customerId, companyId },
      include: { party: { include: { ledgers: true } } },
    });
    if (!customer) {
      throw new NotFoundError('Customer', customerId);
    }

    let partyId = customer.partyId;
    if (!partyId) {
      const party = await tx.party.create({
        data: {
          companyId,
          name: customer.name,
          partyType: customer.category === 'CORPORATE' ? 'COMPANY' : 'INDIVIDUAL',
          email: customer.email,
          phone: customer.phone,
          crNumber: customer.crNumber,
          vatNumber: customer.vatNumber,
          address: customer.address,
          notes: customer.notes,
          isActive: customer.isActive,
        },
      });
      await tx.customer.update({
        where: { id: customer.id },
        data: { partyId: party.id },
      });
      partyId = party.id;
    }

    await PartiesService.syncRolesAndLedgersInTx(tx, companyId, partyId, {
      ensureCustomer: true,
      customerProfile: {
        allowTab: customer.category === 'TAB',
        allowCredit: true,
      },
    });

    const ledger = await tx.partyLedger.findFirst({
      where: { companyId, partyId, ledgerType: 'CUSTOMER' },
    });
    if (!ledger) {
      throw new BadRequestError(`Unable to provision Customer PartyLedger for ${customer.name}.`);
    }
    return { partyId, partyLedgerId: ledger.id, customerName: customer.name };
  }

  /**
   * Finds or creates a tenant-scoped "Walk-in Customer" record and its Party/CustomerLedger
   * so walk-in AR postings (e.g., customer-less Credit Notes) stay in 1:1 parity with GL 1200.
   */
  static async ensureWalkInCustomerInTx(
    tx: Prisma.TransactionClient,
    companyId: string
  ): Promise<{ customerId: string; partyId: string; partyLedgerId: string; customerName: string }> {
    let customer = await tx.customer.findFirst({
      where: { companyId, name: 'Walk-in Customer' },
    });
    if (!customer) {
      customer = await tx.customer.create({
        data: {
          companyId,
          name: 'Walk-in Customer',
          category: 'REGULAR',
          isActive: true,
        },
      });
    }
    const partyCtx = await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, customer.id);
    return {
      customerId: customer.id,
      partyId: partyCtx.partyId,
      partyLedgerId: partyCtx.partyLedgerId,
      customerName: partyCtx.customerName,
    };
  }

  /**
   * Ensures a Party + SupplierProfile + SupplierLedger exist for a legacy `Supplier` record,
   * returning `{ partyId, partyLedgerId }` for atomic transaction posting.
   */
  static async ensurePartyForSupplierIdInTx(
    tx: Prisma.TransactionClient,
    companyId: string,
    supplierId: string
  ): Promise<{ partyId: string; partyLedgerId: string; supplierName: string }> {
    const supplier = await tx.supplier.findFirst({
      where: { id: supplierId, companyId },
      include: { party: { include: { ledgers: true } } },
    });
    if (!supplier) {
      throw new NotFoundError('Supplier', supplierId);
    }

    let partyId = supplier.partyId;
    if (!partyId) {
      const party = await tx.party.create({
        data: {
          companyId,
          name: supplier.name,
          partyType: 'COMPANY',
          email: supplier.email,
          phone: supplier.phone,
          crNumber: supplier.crNumber,
          vatNumber: supplier.vatNumber,
          address: supplier.address,
          notes: supplier.notes,
          isActive: supplier.isActive,
        },
      });
      await tx.supplier.update({
        where: { id: supplier.id },
        data: { partyId: party.id },
      });
      partyId = party.id;
    }

    await PartiesService.syncRolesAndLedgersInTx(tx, companyId, partyId, {
      ensureSupplier: true,
    });

    const ledger = await tx.partyLedger.findFirst({
      where: { companyId, partyId, ledgerType: 'SUPPLIER' },
    });
    if (!ledger) {
      throw new BadRequestError(`Unable to provision Supplier PartyLedger for ${supplier.name}.`);
    }
    return { partyId, partyLedgerId: ledger.id, supplierName: supplier.name };
  }

  /**
   * Multi-signal duplicate check across CR number, VAT number, normalized phone, email, and fuzzy name.
   */
  static async findPotentialDuplicates(companyId: string, input: CheckDuplicatePartyInput) {
    const parties = await rawPrisma.party.findMany({
      where: {
        companyId,
        ...(input.excludePartyId ? { id: { not: input.excludePartyId } } : {}),
      },
      include: {
        customerProfile: true,
        supplierProfile: true,
        ledgers: true,
        customers: { select: { id: true }, take: 1 },
        suppliers: { select: { id: true }, take: 1 },
      },
    });

    const qCr = input.crNumber?.trim().toLowerCase() || '';
    const qVat = input.vatNumber?.trim().toLowerCase() || '';
    const qPhone = normalizePhone(input.phone);
    const qEmail = input.email?.trim().toLowerCase() || '';
    const qNameRaw = input.name?.trim().toLowerCase() || '';
    const qNameNorm = normalizeCompanyName(input.name);

    const matches: any[] = [];

    for (const p of parties) {
      const reasons: string[] = [];
      let score = 0;

      if (qCr && p.crNumber && p.crNumber.trim().toLowerCase() === qCr) {
        reasons.push('CR_NUMBER');
        score += 100;
      }
      if (qVat && p.vatNumber && p.vatNumber.trim().toLowerCase() === qVat) {
        reasons.push('VAT_NUMBER');
        score += 95;
      }
      const pPhone = normalizePhone(p.phone);
      if (qPhone && pPhone && qPhone.length >= 6 && (pPhone === qPhone || pPhone.endsWith(qPhone) || qPhone.endsWith(pPhone))) {
        reasons.push('PHONE');
        score += 85;
      }
      if (qEmail && p.email && p.email.trim().toLowerCase() === qEmail) {
        reasons.push('EMAIL');
        score += 80;
      }

      const pNameRaw = p.name.trim().toLowerCase();
      const pNameNorm = normalizeCompanyName(p.name);
      if (qNameRaw && pNameRaw === qNameRaw) {
        reasons.push('EXACT_NAME');
        score += 90;
      } else if (qNameNorm && pNameNorm) {
        if (qNameNorm === pNameNorm) {
          reasons.push('NORMALIZED_NAME');
          score += 75;
        } else {
          const sim = diceCoefficient(qNameNorm, pNameNorm);
          if (sim >= 0.72 || (qNameNorm.length >= 4 && (pNameNorm.includes(qNameNorm) || qNameNorm.includes(pNameNorm)))) {
            reasons.push('SIMILAR_NAME');
            score += Math.round(sim * 60);
          }
        }
      }

      if (reasons.length > 0) {
        matches.push({
          id: p.id,
          name: p.name,
          partyType: p.partyType,
          phone: p.phone,
          email: p.email,
          crNumber: p.crNumber,
          vatNumber: p.vatNumber,
          address: p.address,
          isActive: p.isActive,
          isCustomer: Boolean(p.customerProfile),
          isSupplier: Boolean(p.supplierProfile),
          customerId: p.customers[0]?.id ?? null,
          supplierId: p.suppliers[0]?.id ?? null,
          ledgers: p.ledgers,
          matchReasons: reasons,
          score,
        });
      }
    }

    matches.sort((a, b) => b.score - a.score);
    return { matches: matches.slice(0, 10) };
  }

  /**
   * Lists Parties filtered by relationship (`CUSTOMER`, `SUPPLIER`, or `ALL`), with independent
   * receivable and payable ledger balances derived directly from `JournalLine` rows.
   */
  static async listParties(
    companyId: string,
    opts?: { role?: 'CUSTOMER' | 'SUPPLIER' | 'ALL'; search?: string; includeInactive?: boolean }
  ) {
    const role = opts?.role ?? 'ALL';
    const search = opts?.search?.trim();

    const where: Prisma.PartyWhereInput = {
      companyId,
      ...(opts?.includeInactive ? {} : { isActive: true }),
      ...(role === 'CUSTOMER' ? { customerProfile: { isNot: null } } : {}),
      ...(role === 'SUPPLIER' ? { supplierProfile: { isNot: null } } : {}),
      ...(search
        ? {
            OR: [
              { name: { contains: search, mode: 'insensitive' } },
              { phone: { contains: search, mode: 'insensitive' } },
              { email: { contains: search, mode: 'insensitive' } },
              { crNumber: { contains: search, mode: 'insensitive' } },
              { vatNumber: { contains: search, mode: 'insensitive' } },
            ],
          }
        : {}),
    };

    const [parties, ledgerSums, openInvoices, openBills] = await Promise.all([
      rawPrisma.party.findMany({
        where,
        include: {
          customerProfile: true,
          supplierProfile: true,
          ledgers: { orderBy: { ledgerType: 'asc' } },
          customers: { select: { id: true, category: true }, take: 1 },
          suppliers: { select: { id: true }, take: 1 },
        },
        orderBy: { name: 'asc' },
      }),
      rawPrisma.journalLine.groupBy({
        by: ['partyLedgerId'],
        where: {
          partyLedgerId: { not: null },
          journalEntry: { companyId, status: { in: ['POSTED', 'REVERSED'] } },
        },
        _sum: { debit: true, credit: true },
      }),
      rawPrisma.invoice.findMany({
        where: { companyId, status: { in: ['ISSUED', 'PARTIALLY_PAID', 'OVERDUE'] } },
        select: { customerId: true, total: true, amountPaid: true, dueDate: true },
      }),
      rawPrisma.purchaseBill.findMany({
        where: { companyId, status: { in: ['PENDING', 'OVERDUE'] } },
        select: { supplierId: true, totalAmount: true, paidAmount: true, creditedAmount: true, dueDate: true },
      }),
    ]);

    const sumByLedgerId = new Map<string, { debit: Decimal; credit: Decimal }>();
    for (const row of ledgerSums) {
      if (!row.partyLedgerId) continue;
      sumByLedgerId.set(row.partyLedgerId, {
        debit: new Decimal((row._sum.debit ?? 0).toString()),
        credit: new Decimal((row._sum.credit ?? 0).toString()),
      });
    }

    const now = new Date();
    const invStatsByCustomer = new Map<string, { count: number; overdueAmount: Decimal }>();
    for (const inv of openInvoices) {
      if (!inv.customerId) continue;
      const out = BHDDecimal.roundBHD(new Decimal(inv.total.toString()).sub(inv.amountPaid.toString()));
      if (out.lte(0)) continue;
      const entry = invStatsByCustomer.get(inv.customerId) ?? { count: 0, overdueAmount: new Decimal(0) };
      entry.count += 1;
      if (inv.dueDate && inv.dueDate < now) {
        entry.overdueAmount = entry.overdueAmount.add(out);
      }
      invStatsByCustomer.set(inv.customerId, entry);
    }

    const billStatsBySupplier = new Map<string, { count: number; overdueAmount: Decimal }>();
    for (const bill of openBills) {
      const out = BHDDecimal.roundBHD(
        new Decimal(bill.totalAmount.toString()).sub(bill.paidAmount.toString()).sub((bill.creditedAmount ?? 0).toString())
      );
      if (out.lte(0)) continue;
      const entry = billStatsBySupplier.get(bill.supplierId) ?? { count: 0, overdueAmount: new Decimal(0) };
      entry.count += 1;
      if (bill.dueDate && bill.dueDate < now) {
        entry.overdueAmount = entry.overdueAmount.add(out);
      }
      billStatsBySupplier.set(bill.supplierId, entry);
    }

    const formatted = parties.map((p) => {
      const arLedger = p.ledgers.find((l) => l.ledgerType === 'CUSTOMER') ?? null;
      const apLedger = p.ledgers.find((l) => l.ledgerType === 'SUPPLIER') ?? null;

      let receivableBalance = new Decimal(0);
      if (arLedger) {
        const s = sumByLedgerId.get(arLedger.id);
        if (s) receivableBalance = BHDDecimal.roundBHD(s.debit.sub(s.credit));
      }

      let payableBalance = new Decimal(0);
      if (apLedger) {
        const s = sumByLedgerId.get(apLedger.id);
        if (s) payableBalance = BHDDecimal.roundBHD(s.credit.sub(s.debit));
      }

      const customerId = p.customers[0]?.id ?? null;
      const supplierId = p.suppliers[0]?.id ?? null;
      const invStat = customerId ? invStatsByCustomer.get(customerId) : undefined;
      const billStat = supplierId ? billStatsBySupplier.get(supplierId) : undefined;

      return {
        id: p.id,
        companyId: p.companyId,
        name: p.name,
        partyType: p.partyType,
        email: p.email,
        phone: p.phone,
        crNumber: p.crNumber,
        vatNumber: p.vatNumber,
        address: p.address,
        notes: p.notes,
        isActive: p.isActive,
        isCustomer: Boolean(p.customerProfile),
        isSupplier: Boolean(p.supplierProfile),
        customerProfile: p.customerProfile
          ? {
              ...p.customerProfile,
              creditLimit: Number(p.customerProfile.creditLimit),
            }
          : null,
        supplierProfile: p.supplierProfile,
        customerId,
        supplierId,
        customerLedger: arLedger
          ? { ...arLedger, balance: receivableBalance.toNumber() }
          : null,
        supplierLedger: apLedger
          ? { ...apLedger, balance: payableBalance.toNumber() }
          : null,
        receivableBalance: receivableBalance.toNumber(),
        payableBalance: payableBalance.toNumber(),
        openInvoiceCount: invStat?.count ?? 0,
        overdueReceivableAmount: BHDDecimal.roundBHD(invStat?.overdueAmount ?? new Decimal(0)).toNumber(),
        openBillCount: billStat?.count ?? 0,
        overduePayableAmount: BHDDecimal.roundBHD(billStat?.overdueAmount ?? new Decimal(0)).toNumber(),
        createdAt: p.createdAt,
        updatedAt: p.updatedAt,
      };
    });

    return { parties: formatted, total: formatted.length };
  }

  /**
   * Retrieves a single Party with full Customer/Supplier profiles, sub-ledger balances, and open document counts.
   */
  static async getPartyById(companyId: string, partyId: string) {
    const party = await rawPrisma.party.findFirst({
      where: { id: partyId, companyId },
      include: {
        customerProfile: true,
        supplierProfile: true,
        ledgers: true,
        customers: { select: { id: true, category: true }, take: 1 },
        suppliers: { select: { id: true }, take: 1 },
      },
    });
    if (!party) {
      throw new NotFoundError('Party', partyId);
    }

    const listResult = await PartiesService.listParties(companyId, { includeInactive: true });
    const enriched = listResult.parties.find((x) => x.id === partyId);
    if (!enriched) {
      throw new NotFoundError('Party', partyId);
    }

    const [openInvoices, openBills] = await Promise.all([
      enriched.customerId
        ? rawPrisma.invoice.findMany({
            where: {
              companyId,
              customerId: enriched.customerId,
              status: { in: ['ISSUED', 'PARTIALLY_PAID', 'OVERDUE', 'PAID'] },
            },
            orderBy: { issueDate: 'desc' },
            take: 50,
          })
        : Promise.resolve([]),
      enriched.supplierId
        ? rawPrisma.purchaseBill.findMany({
            where: {
              companyId,
              supplierId: enriched.supplierId,
              status: { in: ['PENDING', 'OVERDUE', 'PAID'] },
            },
            orderBy: { billDate: 'desc' },
            take: 50,
          })
        : Promise.resolve([]),
    ]);

    return {
      party: enriched,
      openInvoices,
      openBills,
    };
  }

  /**
   * Creates a shared Party and automatically provisions selected Customer/Supplier profiles,
   * Chart of Accounts PartyLedgers, and legacy Customer/Supplier bridge rows.
   */
  static async createParty(companyId: string, userId: string, input: CreatePartyInput) {
    const partyId = await rawPrisma.$transaction(async (tx) => {
      const party = await tx.party.create({
        data: {
          companyId,
          name: input.name,
          partyType: input.partyType,
          email: input.email,
          phone: input.phone,
          crNumber: input.crNumber,
          vatNumber: input.vatNumber,
          address: input.address,
          notes: input.notes,
          isActive: true,
        },
      });

      await PartiesService.syncRolesAndLedgersInTx(tx, companyId, party.id, {
        ensureCustomer: input.isCustomer,
        ensureSupplier: input.isSupplier,
        customerProfile: input.customerProfile,
        supplierProfile: input.supplierProfile,
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PARTY_CREATED',
          entityType: 'Party',
          entityId: party.id,
          newState: {
            name: party.name,
            partyType: party.partyType,
            isCustomer: input.isCustomer,
            isSupplier: input.isSupplier,
          },
        },
      });

      return party.id;
    });

    return PartiesService.getPartyById(companyId, partyId);
  }

  /**
   * Updates Party identity, toggles or configures Customer/Supplier profiles, and synchronizes ledgers.
   */
  static async updateParty(companyId: string, userId: string, partyId: string, input: UpdatePartyInput) {
    await rawPrisma.$transaction(async (tx) => {
      const existing = await tx.party.findFirst({
        where: { id: partyId, companyId },
        include: { customerProfile: true, supplierProfile: true },
      });
      if (!existing) {
        throw new NotFoundError('Party', partyId);
      }

      if (input.isCustomer === false && existing.customerProfile) {
        const arCount = await tx.journalLine.count({
          where: { partyId, partyLedger: { ledgerType: 'CUSTOMER' } },
        });
        if (arCount > 0) {
          throw new BadRequestError(
            'Cannot remove Customer role because posted receivable transactions already exist on this Party.'
          );
        }
        await tx.customerProfile.delete({ where: { partyId } });
      }

      if (input.isSupplier === false && existing.supplierProfile) {
        const apCount = await tx.journalLine.count({
          where: { partyId, partyLedger: { ledgerType: 'SUPPLIER' } },
        });
        if (apCount > 0) {
          throw new BadRequestError(
            'Cannot remove Supplier role because posted payable transactions already exist on this Party.'
          );
        }
        await tx.supplierProfile.delete({ where: { partyId } });
      }

      await tx.party.update({
        where: { id: partyId },
        data: {
          ...(input.name !== undefined ? { name: input.name } : {}),
          ...(input.partyType !== undefined ? { partyType: input.partyType } : {}),
          ...(input.email !== undefined ? { email: input.email } : {}),
          ...(input.phone !== undefined ? { phone: input.phone } : {}),
          ...(input.crNumber !== undefined ? { crNumber: input.crNumber } : {}),
          ...(input.vatNumber !== undefined ? { vatNumber: input.vatNumber } : {}),
          ...(input.address !== undefined ? { address: input.address } : {}),
          ...(input.notes !== undefined ? { notes: input.notes } : {}),
          ...(input.isActive !== undefined ? { isActive: input.isActive } : {}),
        },
      });

      const ensureCustomer = input.isCustomer ?? Boolean(existing.customerProfile);
      const ensureSupplier = input.isSupplier ?? Boolean(existing.supplierProfile);

      if (!ensureCustomer && !ensureSupplier) {
        throw new BadRequestError('A Party must keep at least one active relationship (Customer or Supplier).');
      }

      await PartiesService.syncRolesAndLedgersInTx(tx, companyId, partyId, {
        ensureCustomer,
        ensureSupplier,
        customerProfile: input.customerProfile,
        supplierProfile: input.supplierProfile,
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PARTY_UPDATED',
          entityType: 'Party',
          entityId: partyId,
          newState: {
            name: input.name ?? existing.name,
            isCustomer: ensureCustomer,
            isSupplier: ensureSupplier,
            isActive: input.isActive ?? existing.isActive,
          },
        },
      });
    });

    return PartiesService.getPartyById(companyId, partyId);
  }

  /**
   * Attaches a missing Customer or Supplier role (+ profile + sub-ledger) onto an existing Party.
   */
  static async linkRole(companyId: string, userId: string, partyId: string, input: LinkPartyRoleInput) {
    await rawPrisma.$transaction(async (tx) => {
      const existing = await tx.party.findFirst({ where: { id: partyId, companyId } });
      if (!existing) {
        throw new NotFoundError('Party', partyId);
      }

      await PartiesService.syncRolesAndLedgersInTx(tx, companyId, partyId, {
        ensureCustomer: input.role === 'CUSTOMER',
        ensureSupplier: input.role === 'SUPPLIER',
        customerProfile: input.customerProfile,
        supplierProfile: input.supplierProfile,
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'PARTY_ROLE_LINKED',
          entityType: 'Party',
          entityId: partyId,
          newState: { role: input.role },
        },
      });
    });

    return PartiesService.getPartyById(companyId, partyId);
  }

  /**
   * Builds a ledger-derived Statement of Account for either the Customer (1200) or Supplier (2010)
   * relationship of a Party without ever netting Receivables against Payables.
   */
  static async getPartyStatement(
    companyId: string,
    partyId: string,
    opts: { ledgerType: PartyLedgerType; startDate?: Date; endDate?: Date }
  ) {
    const party = await rawPrisma.party.findFirst({
      where: { id: partyId, companyId },
      include: {
        company: {
          select: { name: true, legalName: true, crNumber: true, vatNumber: true, address: true, currency: true },
        },
        ledgers: {
          where: { ledgerType: opts.ledgerType },
          take: 1,
        },
        customerProfile: true,
        supplierProfile: true,
      },
    });
    if (!party) {
      throw new NotFoundError('Party', partyId);
    }

    const ledger = party.ledgers[0];
    if (!ledger) {
      throw new BadRequestError(
        `Party '${party.name}' does not have an active ${opts.ledgerType.toLowerCase()} ledger.`
      );
    }

    const isDebitNormal = ledger.ledgerType === 'CUSTOMER';

    const openingWhere: Prisma.JournalLineWhereInput = {
      partyLedgerId: ledger.id,
      journalEntry: {
        companyId,
        status: { in: ['POSTED', 'REVERSED'] },
        ...(opts.startDate ? { transactionDate: { lt: opts.startDate } } : { transactionDate: { lt: new Date(0) } }),
      },
    };

    const openingAgg = opts.startDate
      ? await rawPrisma.journalLine.aggregate({
          where: openingWhere,
          _sum: { debit: true, credit: true },
        })
      : { _sum: { debit: 0, credit: 0 } };

    const openDr = new Decimal((openingAgg._sum.debit ?? 0).toString());
    const openCr = new Decimal((openingAgg._sum.credit ?? 0).toString());
    let runningBalance = BHDDecimal.roundBHD(isDebitNormal ? openDr.sub(openCr) : openCr.sub(openDr));
    const openingBalance = runningBalance.toNumber();

    const dateFilter: Prisma.DateTimeFilter = {};
    if (opts.startDate) dateFilter.gte = opts.startDate;
    if (opts.endDate) dateFilter.lte = opts.endDate;

    const periodLines = await rawPrisma.journalLine.findMany({
      where: {
        partyLedgerId: ledger.id,
        journalEntry: {
          companyId,
          status: { in: ['POSTED', 'REVERSED'] },
          ...(opts.startDate || opts.endDate ? { transactionDate: dateFilter } : {}),
        },
      },
      include: {
        journalEntry: {
          select: {
            id: true,
            entryNumber: true,
            transactionDate: true,
            referenceType: true,
            referenceId: true,
            description: true,
          },
        },
      },
      orderBy: [{ journalEntry: { transactionDate: 'asc' } }, { id: 'asc' }],
    });

    let totalDebit = new Decimal(0);
    let totalCredit = new Decimal(0);

    const rows = periodLines.map((line) => {
      const dr = BHDDecimal.roundBHD(new Decimal(line.debit.toString()));
      const cr = BHDDecimal.roundBHD(new Decimal(line.credit.toString()));
      totalDebit = totalDebit.add(dr);
      totalCredit = totalCredit.add(cr);
      runningBalance = BHDDecimal.roundBHD(
        isDebitNormal ? runningBalance.add(dr).sub(cr) : runningBalance.add(cr).sub(dr)
      );

      return {
        id: line.id,
        date: line.journalEntry.transactionDate,
        entryNumber: line.journalEntry.entryNumber,
        referenceType: line.journalEntry.referenceType,
        referenceId: line.journalEntry.referenceId,
        description: line.description || line.journalEntry.description,
        debit: dr.toNumber(),
        credit: cr.toNumber(),
        runningBalance: runningBalance.toNumber(),
      };
    });

    return {
      company: party.company,
      party: {
        id: party.id,
        name: party.name,
        partyType: party.partyType,
        crNumber: party.crNumber,
        vatNumber: party.vatNumber,
        phone: party.phone,
        email: party.email,
        address: party.address,
      },
      ledger: {
        id: ledger.id,
        code: ledger.code,
        name: ledger.name,
        ledgerType: ledger.ledgerType,
        normalBalance: isDebitNormal ? 'DEBIT' : 'CREDIT',
      },
      period: {
        startDate: opts.startDate ?? null,
        endDate: opts.endDate ?? null,
      },
      openingBalance,
      totalDebit: BHDDecimal.roundBHD(totalDebit).toNumber(),
      totalCredit: BHDDecimal.roundBHD(totalCredit).toNumber(),
      closingBalance: runningBalance.toNumber(),
      transactions: rows,
    };
  }
}
