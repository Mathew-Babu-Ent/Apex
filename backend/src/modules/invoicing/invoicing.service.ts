import Decimal from 'decimal.js';
import { AccountCategory, NormalBalance, Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { JournalService } from '../accounting/journal.service.js';
import { TransactionEngine } from '../transactions/transaction.engine.js';
import { PartiesService } from '../parties/parties.service.js';
import {
  CancelInvoiceInput,
  CreateCustomerInput,
  CreateInvoiceInput,
  CustomerTabTransactionInput,
  UpdateCustomerInput,
  UpdateInvoiceInput,
  UpdateInvoiceStatusInput,
} from './invoicing.schemas.js';

export class InvoicingService {
  /**
   * Concurrency-safe atomic generation of sequential gapless invoice number (e.g. `INV-2026-0001`).
   */
  static async getNextInvoiceNumber(
    companyId: string,
    tx: Prisma.TransactionClient | typeof rawPrisma = rawPrisma
  ): Promise<string> {
    const currentYear = new Date().getFullYear();

    const sequence = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: 'INVOICE',
          year: currentYear,
        },
      },
      update: {
        currentValue: { increment: 1 },
      },
      create: {
        companyId,
        docType: 'INVOICE',
        year: currentYear,
        currentValue: 1,
      },
    });

    const padded = sequence.currentValue.toString().padStart(4, '0');
    return `INV-${currentYear}-${padded}`;
  }

  /**
   * Create a Bahrain NBR-Compliant Tax Invoice and automatically link to Accounts Receivable (1200).
   * Works with an existing customerId, inline customer creation, or walk-in customer (no prior customer required).
   */
  static async createInvoice(
    companyId: string,
    userId: string,
    input: CreateInvoiceInput & { id?: string }
  ) {
    return rawPrisma.$transaction((tx) => InvoicingService.createInvoiceInTx(tx, companyId, userId, input));
  }

  /**
   * Transaction-scoped invoice creation shared between direct invoice entry and Estimate conversion.
   */
  static async createInvoiceInTx(
    tx: Prisma.TransactionClient,
    companyId: string,
    userId: string,
    input: CreateInvoiceInput & { id?: string }
  ) {
    if (input.saleId) {
      await assertTenantOwned(
        tx.sale.findFirst({ where: { id: input.saleId, companyId } }),
        'Sale',
        input.saleId
      );
    }

    const lineProductIds = Array.from(
      new Set(input.lines.map((l) => l.productId).filter((id): id is string => Boolean(id)))
    );
    if (lineProductIds.length > 0) {
      const tenantProducts = await tx.product.findMany({
        where: { id: { in: lineProductIds }, companyId },
        select: { id: true },
      });
      const validSet = new Set(tenantProducts.map((p) => p.id));
      const invalidId = lineProductIds.find((id) => !validSet.has(id));
      if (invalidId) {
        throw new NotFoundError('Product', invalidId);
      }
    }

    let customer = input.customerId
      ? await tx.customer.findFirst({ where: { id: input.customerId, companyId } })
      : null;

    if (input.customerId && !customer) {
      throw new NotFoundError('Customer', input.customerId);
    }

    if (!customer && input.inlineCustomer) {
      customer = await tx.customer.create({
        data: {
          companyId,
          name: input.inlineCustomer.name,
          category: input.inlineCustomer.category ?? 'CUSTOMER',
          email: input.inlineCustomer.email || undefined,
          phone: input.inlineCustomer.phone || undefined,
          crNumber: input.inlineCustomer.crNumber || undefined,
          vatNumber: input.inlineCustomer.vatNumber || undefined,
          address: input.inlineCustomer.address || undefined,
        },
      });
    }

    const customerLabel = customer?.name || 'Walk-in Customer';

    let subtotal = new Decimal(0);
    let taxTotal = new Decimal(0);
    const computedLines = [];

    for (const line of input.lines) {
      const qty = new Decimal(line.quantity);
      const unitPrice = BHDDecimal.roundBHD(line.unitPrice);
      const taxRate = new Decimal(line.taxRate);

      const lineNet = BHDDecimal.roundBHD(unitPrice.mul(qty));
      const lineTax = BHDDecimal.roundBHD(lineNet.mul(taxRate));
      const lineTotal = lineNet.add(lineTax);

      subtotal = subtotal.add(lineNet);
      taxTotal = taxTotal.add(lineTax);

      computedLines.push({
        productId: line.productId,
        description: line.description,
        specifications: line.specifications || undefined,
        quantity: qty.toNumber(),
        unitPrice: unitPrice.toNumber(),
        taxRate: taxRate.toNumber(),
        taxAmount: lineTax.toNumber(),
        lineTotal: lineTotal.toNumber(),
      });
    }

    const grandTotal = subtotal.add(taxTotal);
    const invoiceNumber = await InvoicingService.getNextInvoiceNumber(companyId, tx);

    const hasDueDate = Boolean(input.dueDate && String(input.dueDate).trim().length > 0);
    const resolvedDueDate = hasDueDate ? new Date(input.dueDate!) : new Date();
    const resolvedPaymentTerms =
      input.paymentTerms || (hasDueDate ? 'Due on Receipt' : 'NO_DUE_DATE');

    const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    const invoice = await tx.invoice.create({
      data: {
        ...(input.id && uuidRegex.test(input.id) ? { id: input.id } : {}),
        companyId,
        saleId: input.saleId,
        customerId: customer?.id ?? undefined,
        invoiceNumber,
        invoiceType: 'SALES',
        issueDate: new Date(),
        dueDate: resolvedDueDate,
        subtotal: subtotal.toNumber(),
        taxTotal: taxTotal.toNumber(),
        total: grandTotal.toNumber(),
        amountPaid: 0,
        status: 'ISSUED',
        notes: input.notes,
        orderNumber: input.orderNumber || undefined,
        subject: input.subject || undefined,
        paymentTerms: resolvedPaymentTerms,
        templateFamily: input.templateFamily || 'APEX_MODERN',
        isTaxInclusive: input.isTaxInclusive ?? false,
        customerNotes: input.customerNotes || undefined,
        termsAndConditions: input.termsAndConditions || undefined,
        lines: {
          create: computedLines,
        },
      },
      include: {
        customer: true,
        lines: true,
        company: {
          select: {
            name: true,
            legalName: true,
            crNumber: true,
            vatNumber: true,
            currency: true,
          },
        },
      },
    });

    const partyCtx = customer
      ? await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, customer.id)
      : null;

    const journalEntry = await TransactionEngine.executeTransaction(
      'SALE_CREDIT',
      {
        companyId,
        userId,
        referenceId: invoice.id,
        referenceNumber: invoiceNumber,
        description: `Tax Invoice ${invoiceNumber} issued to ${customerLabel}`,
        subtotal,
        taxAmount: taxTotal,
        totalAmount: grandTotal,
        customerId: customer?.id ?? 'walk-in',
        partyId: partyCtx?.partyId,
      },
      1,
      tx
    );

    return {
      ...invoice,
      journalEntryNumber: journalEntry.entryNumber,
    };
  }

  /**
   * Get single invoice with full NBR tax breakdown and customer details.
   */
  static async getInvoiceById(companyId: string, invoiceId: string) {
    const invoice = await rawPrisma.invoice.findFirst({
      where: { id: invoiceId, companyId },
      include: {
        customer: true,
        lines: {
          include: {
            product: {
              select: { sku: true, barcode: true },
            },
          },
        },
        company: {
          select: {
            name: true,
            legalName: true,
            crNumber: true,
            vatNumber: true,
            currency: true,
            country: true,
          },
        },
      },
    });

    if (!invoice) {
      throw new NotFoundError('Invoice', invoiceId);
    }

    const total = new Decimal(invoice.total.toString());
    const paid = new Decimal(invoice.amountPaid.toString());
    const credited = new Decimal(invoice.creditedAmount.toString());
    const balanceDue = BHDDecimal.roundBHD(total.sub(paid).sub(credited));

    return {
      ...invoice,
      balanceDue: balanceDue.toNumber(),
      isFullyPaid: balanceDue.lessThanOrEqualTo(0),
    };
  }

  /**
   * Update invoice payment status and post double-entry AR collection (`DR 1010 Cash / 1020 Bank`, `CR 1200 AR`).
   */
  static async updateInvoiceStatus(
    companyId: string,
    userId: string,
    invoiceId: string,
    input: UpdateInvoiceStatusInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const invoice = await tx.invoice.findFirst({
        where: { id: invoiceId, companyId },
        include: { customer: true },
      });

      if (!invoice) {
        throw new NotFoundError('Invoice', invoiceId);
      }

      if (invoice.status === 'CANCELLED') {
        throw new BadRequestError(`Cancelled invoice ${invoice.invoiceNumber} cannot be modified.`);
      }

      const total = new Decimal(invoice.total.toString());
      const prevPaid = new Decimal(invoice.amountPaid.toString());
      const credited = new Decimal((invoice.creditedAmount ?? 0).toString());
      const maxCollectable = BHDDecimal.roundBHD(total.sub(credited));
      const amountPaid =
        input.amountPaid !== undefined
          ? BHDDecimal.roundBHD(input.amountPaid)
          : input.status === 'PAID'
            ? maxCollectable
            : prevPaid;

      if (amountPaid.lessThan(0)) {
        throw new BadRequestError('Paid amount cannot be negative.');
      }

      if (amountPaid.greaterThan(maxCollectable)) {
        throw new BadRequestError(
          `Paid amount (${amountPaid.toFixed(3)} BHD) exceeds remaining collectible balance after credit notes (${maxCollectable.toFixed(3)} BHD).`
        );
      }

      let computedStatus = input.status;
      if (input.status !== 'CANCELLED') {
        if (amountPaid.add(credited).greaterThanOrEqualTo(total)) {
          computedStatus = 'PAID';
        } else if (amountPaid.add(credited).greaterThan(0)) {
          computedStatus = 'PARTIALLY_PAID';
        }
      }

      const deltaPaid = BHDDecimal.roundBHD(amountPaid.sub(prevPaid));
      let paymentJournalNumber: string | null = null;
      if (deltaPaid.gt(0) && input.status !== 'CANCELLED') {
        const customerName = invoice.customer?.name || 'Customer';
        const partyCtx = invoice.customerId
          ? await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, invoice.customerId)
          : null;
        const lines: any[] = [];
        if (input.paymentMethod === 'SPLIT') {
          const cashShare = input.cashAmount !== undefined
            ? BHDDecimal.roundBHD(input.cashAmount)
            : BHDDecimal.roundBHD(deltaPaid.div(2));
          const bankShare = input.bankAmount !== undefined
            ? BHDDecimal.roundBHD(input.bankAmount)
            : BHDDecimal.roundBHD(deltaPaid.sub(cashShare));
          lines.push(
            { accountCode: '1010', debit: cashShare, credit: new Decimal(0), description: `Cash share for ${invoice.invoiceNumber}` },
            { accountCode: '1020', debit: bankShare, credit: new Decimal(0), description: `Bank share for ${invoice.invoiceNumber}` },
          );
        } else {
          const cashOrBankCode = input.paymentMethod === 'CASH' ? '1010' : '1020';
          lines.push({
            accountCode: cashOrBankCode,
            debit: deltaPaid,
            credit: new Decimal(0),
            description: `Payment received via ${input.paymentMethod ?? 'BANK'} for ${invoice.invoiceNumber}`,
          });
        }
        lines.push({
          accountCode: '1200',
          debit: new Decimal(0),
          credit: deltaPaid,
          description: `AR settlement for ${invoice.invoiceNumber}`,
          partyId: partyCtx?.partyId,
          partyLedgerId: partyCtx?.partyLedgerId,
        });

        const je = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `Invoice payment collected (${invoice.invoiceNumber}) from ${customerName}`,
            referenceType: 'INVOICE_PAYMENT',
            referenceId: invoice.id,
            lines,
          },
          tx
        );
        paymentJournalNumber = je.entryNumber;

        if (partyCtx) {
          await tx.receiptAllocation.create({
            data: {
              companyId,
              invoiceId: invoice.id,
              journalEntryId: je.id,
              amount: deltaPaid.toNumber(),
              allocationDate: new Date(),
              notes: `Invoice payment collected (${invoice.invoiceNumber})`,
            },
          });
        }
      }

      const updated = await tx.invoice.update({
        where: { id: invoiceId },
        data: {
          status: computedStatus,
          amountPaid: amountPaid.toNumber(),
        },
        include: {
          customer: true,
          lines: true,
        },
      });

      return {
        ...updated,
        paymentJournalNumber,
      };
    });
  }

  /**
   * Unified Invoices Hub across all 3 business types:
   * - SALES: B2B Tax Invoices + POS Checkout Sales Receipts
   * - PURCHASES: Purchase Bills + Inventory Purchase Stock Intakes
   * - EXPENSES: Recorded Expenses labeled with category (e.g. `Expenses/Rent`)
   */
  static async listInvoices(
    companyId: string,
    status?: string,
    customerId?: string,
    limit = 50,
    offset = 0,
    invoiceType?: 'ALL' | 'SALES' | 'PURCHASES' | 'EXPENSES'
  ) {
    const filterType = invoiceType ?? 'ALL';
    const wantSales = filterType === 'ALL' || filterType === 'SALES';
    const wantPurchases = (filterType === 'ALL' || filterType === 'PURCHASES') && !customerId;
    const wantExpenses = (filterType === 'ALL' || filterType === 'EXPENSES') && !customerId;

    const [salesInvoices, legacySales, purchaseBills, purchaseMovements, expenses] =
      await Promise.all([
        wantSales
          ? rawPrisma.invoice.findMany({
              where: {
                companyId,
                ...(status ? { status: status as any } : {}),
                ...(customerId ? { customerId } : {}),
              },
              include: {
                customer: { select: { id: true, name: true, vatNumber: true, category: true } },
                lines: true,
                _count: { select: { lines: true } },
              },
              orderBy: { createdAt: 'desc' },
              take: limit,
            })
          : Promise.resolve([]),
        wantSales && !status
          ? rawPrisma.sale.findMany({
              where: {
                companyId,
                invoice: null,
                ...(customerId ? { customerId } : {}),
              },
              include: {
                customer: { select: { id: true, name: true, vatNumber: true } },
                lines: { include: { product: { select: { name: true } } } },
              },
              orderBy: { createdAt: 'desc' },
              take: limit,
            })
          : Promise.resolve([]),
        wantPurchases
          ? rawPrisma.purchaseBill.findMany({
              where: { companyId },
              include: {
                supplier: { select: { id: true, name: true } },
                items: true,
              },
              orderBy: { billDate: 'desc' },
              take: limit,
            })
          : Promise.resolve([]),
        wantPurchases
          ? rawPrisma.stockMovement.findMany({
              where: { companyId, movementType: 'PURCHASE_RECEIPT' },
              select: {
                id: true,
                quantity: true,
                costPerUnit: true,
                totalCost: true,
                paymentMethod: true,
                referenceId: true,
                timestamp: true,
                product: { select: { id: true, name: true, sku: true } },
                supplier: { select: { id: true, name: true } },
              },
              orderBy: { timestamp: 'desc' },
              take: limit,
            })
          : Promise.resolve([]),
        wantExpenses
          ? rawPrisma.expense.findMany({
              where: { companyId },
              select: {
                id: true,
                amount: true,
                taxAmount: true,
                total: true,
                paymentMethod: true,
                expenseDate: true,
                description: true,
                createdAt: true,
                category: { select: { id: true, name: true } },
                supplier: { select: { id: true, name: true } },
              },
              orderBy: { expenseDate: 'desc' },
              take: limit,
            })
          : Promise.resolve([]),
      ]);

    const billNums = new Set(purchaseBills.map((b) => b.billNumber));
    const unified: any[] = [];

    for (const inv of salesInvoices) {
      unified.push({
        ...inv,
        invoiceType: 'SALES',
        categoryLabel: inv.saleId ? 'Sales / POS' : 'Sales / Tax Invoice',
        partyName: inv.customer?.name ?? 'Walk-in Customer',
        isReadOnlyEntry: Boolean(inv.saleId),
      });
    }

    for (const sale of legacySales) {
      unified.push({
        id: sale.id,
        companyId,
        saleId: sale.id,
        customerId: sale.customerId,
        invoiceNumber: sale.receiptNumber,
        invoiceType: 'SALES',
        categoryLabel: 'Sales / POS',
        partyName: sale.customer?.name ?? 'Walk-in Customer',
        customer: sale.customer ?? { id: null, name: 'Walk-in Customer' },
        issueDate: sale.createdAt,
        dueDate: sale.createdAt,
        subtotal: sale.subtotal,
        taxTotal: sale.taxTotal,
        total: sale.total,
        amountPaid: sale.total,
        status: 'PAID',
        notes: 'POS Sale Receipt',
        lines: sale.lines.map((l) => ({
          description: l.product.name,
          quantity: l.quantity,
          unitPrice: l.unitPrice,
          taxRate: l.taxRate,
          taxAmount: l.taxAmount,
          lineTotal: l.lineTotal,
        })),
        createdAt: sale.createdAt,
        isReadOnlyEntry: true,
      });
    }

    for (const bill of purchaseBills) {
      unified.push({
        id: bill.id,
        companyId,
        invoiceNumber: bill.billNumber,
        invoiceType: 'PURCHASES',
        categoryLabel: bill.notes?.includes('Inventory Stock Purchase')
          ? 'Purchases / Stock'
          : 'Purchases / Supplier Bill',
        partyName: bill.supplier.name,
        customer: { id: bill.supplierId, name: bill.supplier.name },
        issueDate: bill.billDate,
        dueDate: bill.dueDate,
        subtotal: bill.subtotal,
        taxTotal: bill.taxAmount,
        total: bill.totalAmount,
        amountPaid: bill.paidAmount,
        creditedAmount: bill.creditedAmount,
        status: bill.status === 'PENDING' ? 'ISSUED' : bill.status,
        notes: bill.notes,
        lines: bill.items.map((it) => ({
          description: it.description,
          quantity: it.quantity,
          unitPrice: it.unitCost,
          taxRate: it.taxRate,
          taxAmount: it.taxAmount,
          lineTotal: it.lineTotal,
        })),
        createdAt: bill.createdAt,
        isReadOnlyEntry: true,
      });
    }

    for (const mov of purchaseMovements) {
      const refNum = mov.referenceId || `STK-${mov.id.slice(0, 6).toUpperCase()}`;
      if (billNums.has(refNum)) continue;
      const isCredit = mov.paymentMethod === 'CREDIT';
      unified.push({
        id: mov.id,
        companyId,
        invoiceNumber: refNum,
        invoiceType: 'PURCHASES',
        categoryLabel: 'Purchases / Stock',
        partyName: mov.supplier?.name ?? `Stock (${mov.product.sku})`,
        customer: { id: mov.supplier?.id ?? null, name: mov.supplier?.name ?? 'Inventory Supplier' },
        issueDate: mov.timestamp,
        dueDate: mov.timestamp,
        subtotal: mov.totalCost,
        taxTotal: 0,
        total: mov.totalCost,
        amountPaid: isCredit ? 0 : mov.totalCost,
        status: isCredit ? 'ISSUED' : 'PAID',
        notes: `Inventory purchase (${mov.product.name})`,
        lines: [
          {
            description: `${mov.product.name} (${mov.product.sku})`,
            quantity: mov.quantity,
            unitPrice: mov.costPerUnit,
            taxRate: 0,
            taxAmount: 0,
            lineTotal: mov.totalCost,
          },
        ],
        createdAt: mov.timestamp,
        isReadOnlyEntry: true,
      });
    }

    for (const exp of expenses) {
      const catName = exp.category?.name || 'Other';
      unified.push({
        id: exp.id,
        companyId,
        invoiceNumber: `EXP-${exp.id.slice(0, 6).toUpperCase()}`,
        invoiceType: 'EXPENSES',
        categoryLabel: `Expenses/${catName}`,
        partyName: exp.supplier?.name ?? exp.description,
        customer: { id: exp.supplier?.id ?? null, name: exp.supplier?.name ?? exp.description },
        issueDate: exp.expenseDate,
        dueDate: exp.expenseDate,
        subtotal: exp.amount,
        taxTotal: exp.taxAmount,
        total: exp.total,
        amountPaid: exp.total,
        status: 'PAID',
        notes: `${exp.description} (${exp.paymentMethod})`,
        lines: [
          {
            description: `${catName}: ${exp.description}`,
            quantity: 1,
            unitPrice: exp.amount,
            taxRate: 0,
            taxAmount: exp.taxAmount,
            lineTotal: exp.total,
          },
        ],
        createdAt: exp.createdAt,
        isReadOnlyEntry: true,
      });
    }

    unified.sort((a, b) => {
      const da = new Date(a.createdAt ?? a.issueDate).getTime();
      const db = new Date(b.createdAt ?? b.issueDate).getTime();
      return db - da;
    });

    const sliced = unified.slice(offset, offset + limit);
    return { total: unified.length, limit, offset, invoices: sliced };
  }

  // =========================================================================
  // CUSTOMER DIRECTORY & TAB SYSTEM
  // =========================================================================

  static async createCustomer(companyId: string, input: CreateCustomerInput) {
    return rawPrisma.$transaction(async (tx) => {
      const customer = await tx.customer.create({
        data: {
          companyId,
          name: input.name,
          category: input.category ?? 'CUSTOMER',
          email: input.email || undefined,
          phone: input.phone || undefined,
          crNumber: input.crNumber || undefined,
          vatNumber: input.vatNumber || undefined,
          address: input.address || undefined,
          notes: input.notes || undefined,
          payablesBalance: input.payablesBalance ?? 0,
        },
      });
      await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, customer.id);
      return tx.customer.findUniqueOrThrow({ where: { id: customer.id } });
    });
  }

  static async updateCustomer(companyId: string, customerId: string, input: UpdateCustomerInput) {
    const existing = await rawPrisma.customer.findFirst({ where: { id: customerId, companyId } });
    if (!existing) throw new NotFoundError('Customer', customerId);

    return rawPrisma.$transaction(async (tx) => {
      const updated = await tx.customer.update({
        where: { id: customerId },
        data: {
          ...(input.name !== undefined ? { name: input.name } : {}),
          ...(input.category !== undefined ? { category: input.category } : {}),
          ...(input.email !== undefined ? { email: input.email || null } : {}),
          ...(input.phone !== undefined ? { phone: input.phone || null } : {}),
          ...(input.crNumber !== undefined ? { crNumber: input.crNumber || null } : {}),
          ...(input.vatNumber !== undefined ? { vatNumber: input.vatNumber || null } : {}),
          ...(input.address !== undefined ? { address: input.address || null } : {}),
          ...(input.notes !== undefined ? { notes: input.notes || null } : {}),
          ...(input.isActive !== undefined ? { isActive: input.isActive } : {}),
        },
      });
      if (updated.partyId) {
        await tx.party.update({
          where: { id: updated.partyId },
          data: {
            ...(input.name !== undefined ? { name: input.name } : {}),
            ...(input.category !== undefined
              ? { partyType: input.category === 'CORPORATE' ? 'COMPANY' : 'INDIVIDUAL' }
              : {}),
            ...(input.email !== undefined ? { email: input.email || null } : {}),
            ...(input.phone !== undefined ? { phone: input.phone || null } : {}),
            ...(input.crNumber !== undefined ? { crNumber: input.crNumber || null } : {}),
            ...(input.vatNumber !== undefined ? { vatNumber: input.vatNumber || null } : {}),
            ...(input.address !== undefined ? { address: input.address || null } : {}),
            ...(input.notes !== undefined ? { notes: input.notes || null } : {}),
            ...(input.isActive !== undefined ? { isActive: input.isActive } : {}),
          },
        });
      }
      await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, updated.id);
      return tx.customer.findUniqueOrThrow({ where: { id: updated.id } });
    });
  }

  static async listCustomers(companyId: string, search?: string, category?: string) {
    const [customers, openInvoices, unappliedCreditNotes] = await Promise.all([
      rawPrisma.customer.findMany({
        where: {
          companyId,
          isActive: true,
          ...(category ? { category } : {}),
          ...(search
            ? {
                OR: [
                  { name: { contains: search, mode: 'insensitive' } },
                  { phone: { contains: search, mode: 'insensitive' } },
                  { email: { contains: search, mode: 'insensitive' } },
                  { crNumber: { contains: search, mode: 'insensitive' } },
                ],
              }
            : {}),
        },
        include: {
          _count: {
            select: { sales: true, invoices: true },
          },
        },
        orderBy: { name: 'asc' },
      }),
      rawPrisma.invoice.findMany({
        where: {
          companyId,
          customerId: { not: null },
          status: { in: ['ISSUED', 'PARTIALLY_PAID', 'OVERDUE'] },
        },
        select: { customerId: true, total: true, amountPaid: true, creditedAmount: true },
      }),
      rawPrisma.creditNote.findMany({
        where: {
          companyId,
          customerId: { not: null },
          status: { in: ['ISSUED', 'PARTIALLY_APPLIED'] },
        },
        select: { customerId: true, totalAmount: true, appliedAmount: true },
      }),
    ]);

    const receivablesMap = new Map<string, Decimal>();
    for (const inv of openInvoices) {
      if (!inv.customerId) continue;
      const due = new Decimal(inv.total.toString())
        .sub(new Decimal(inv.amountPaid.toString()))
        .sub(new Decimal(inv.creditedAmount.toString()));
      if (due.gt(0)) {
        receivablesMap.set(
          inv.customerId,
          (receivablesMap.get(inv.customerId) ?? new Decimal(0)).add(due)
        );
      }
    }
    for (const cn of unappliedCreditNotes) {
      if (!cn.customerId) continue;
      const unapplied = new Decimal(cn.totalAmount.toString()).sub(
        new Decimal(cn.appliedAmount.toString())
      );
      if (unapplied.gt(0)) {
        receivablesMap.set(
          cn.customerId,
          (receivablesMap.get(cn.customerId) ?? new Decimal(0)).sub(unapplied)
        );
      }
    }

    return customers.map((c) => {
      const receivables = BHDDecimal.roundBHD(receivablesMap.get(c.id) ?? new Decimal(0)).toNumber();
      const payables = BHDDecimal.roundBHD(new Decimal(c.payablesBalance.toString())).toNumber();
      return {
        ...c,
        receivablesBalance: receivables,
        payablesBalance: payables,
        outstandingBalance: BHDDecimal.roundBHD(new Decimal(receivables).sub(payables)).toNumber(),
      };
    });
  }

  static async getCustomerDetails(companyId: string, customerId: string) {
    const customer = await rawPrisma.customer.findFirst({
      where: { id: customerId, companyId },
      include: {
        invoices: {
          orderBy: { issueDate: 'desc' },
          take: 50,
        },
        sales: {
          orderBy: { createdAt: 'desc' },
          take: 25,
        },
      },
    });
    if (!customer) throw new NotFoundError('Customer', customerId);

    let receivables = new Decimal(0);
    for (const inv of customer.invoices) {
      if (['ISSUED', 'PARTIALLY_PAID', 'OVERDUE'].includes(inv.status)) {
        const due = new Decimal(inv.total.toString())
          .sub(new Decimal(inv.amountPaid.toString()))
          .sub(new Decimal(inv.creditedAmount.toString()));
        if (due.gt(0)) receivables = receivables.add(due);
      }
    }

    return {
      customer: {
        ...customer,
        receivablesBalance: BHDDecimal.roundBHD(receivables).toNumber(),
        payablesBalance: BHDDecimal.roundBHD(new Decimal(customer.payablesBalance.toString())).toNumber(),
      },
    };
  }

  /**
   * Customer Tab & Payable Operations:
   * - CHARGE: Posts an open credit Tab invoice (DR 1200 AR, CR 4010 Sales Revenue).
   * - COLLECT_PAYMENT: Applies payment to open invoices/tab (DR 1010 Cash / 1020 Bank, CR 1200 AR).
   * - ADD_PAYABLE: Records payable / refund credit owed to customer (DR 6090 Other Expense, CR 2010 AP).
   * - SETTLE_PAYABLE: Pays out payable balance to customer (DR 2010 AP, CR 1010 Cash / 1020 Bank).
   */
  static async recordCustomerTabTransaction(
    companyId: string,
    userId: string,
    customerId: string,
    input: CustomerTabTransactionInput
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const customer = await tx.customer.findFirst({ where: { id: customerId, companyId } });
      if (!customer) throw new NotFoundError('Customer', customerId);

      const amtDec = BHDDecimal.roundBHD(new Decimal(input.amount));
      const cashOrBankCode = input.paymentMethod === 'CASH' ? '1010' : '1020';
      const descBase = input.description?.trim() || `${input.action} — ${customer.name}`;

      if (input.action === 'CHARGE') {
        const invoiceNumber = await this.getNextInvoiceNumber(companyId, tx);
        const invoice = await tx.invoice.create({
          data: {
            companyId,
            customerId: customer.id,
            invoiceNumber,
            invoiceType: 'SALES',
            issueDate: new Date(),
            dueDate: new Date(Date.now() + 30 * 24 * 60 * 60 * 1000),
            subtotal: amtDec.toNumber(),
            taxTotal: 0,
            total: amtDec.toNumber(),
            amountPaid: 0,
            status: 'ISSUED',
            notes: `Customer Tab Charge: ${descBase}`,
            lines: {
              create: [
                {
                  description: descBase,
                  quantity: 1,
                  unitPrice: amtDec.toNumber(),
                  taxRate: 0,
                  taxAmount: 0,
                  lineTotal: amtDec.toNumber(),
                },
              ],
            },
          },
        });

        const partyCtx = await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, customer.id);
        const je = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `Customer Tab charge (${invoiceNumber}): ${customer.name}`,
            referenceType: 'CUSTOMER_TAB',
            referenceId: invoice.id,
            lines: [
              { accountCode: '1200', debit: amtDec, credit: new Decimal(0), description: descBase, partyId: partyCtx.partyId, partyLedgerId: partyCtx.partyLedgerId },
              { accountCode: '4010', debit: new Decimal(0), credit: amtDec, description: descBase },
            ],
          },
          tx
        );
        return { action: input.action, invoice, journalEntryNumber: je.entryNumber };
      }

      if (input.action === 'COLLECT_PAYMENT') {
        const partyCtx = await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, customer.id);
        // Apply received payment across oldest unpaid invoices FIFO
        const unpaid = await tx.invoice.findMany({
          where: {
            companyId,
            customerId: customer.id,
            status: { in: ['ISSUED', 'PARTIALLY_PAID', 'OVERDUE'] },
          },
          orderBy: { issueDate: 'asc' },
        });

        const appliedInvoices: { invoiceId: string; amount: number }[] = [];
        let remaining = amtDec;
        for (const inv of unpaid) {
          if (remaining.lte(0)) break;
          const total = new Decimal(inv.total.toString());
          const paid = new Decimal(inv.amountPaid.toString());
          const due = total.sub(paid);
          if (due.lte(0)) continue;

          const apply = remaining.gte(due) ? due : remaining;
          const nextPaid = BHDDecimal.roundBHD(paid.add(apply));
          const nextStatus = nextPaid.gte(total) ? 'PAID' : 'PARTIALLY_PAID';
          await tx.invoice.update({
            where: { id: inv.id },
            data: { amountPaid: nextPaid.toNumber(), status: nextStatus },
          });
          appliedInvoices.push({ invoiceId: inv.id, amount: BHDDecimal.roundBHD(apply).toNumber() });
          remaining = remaining.sub(apply);
        }

        const je = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `Customer Tab payment collected from ${customer.name}`,
            referenceType: 'CUSTOMER_TAB_PAYMENT',
            referenceId: customer.id,
            lines: [
              { accountCode: cashOrBankCode, debit: amtDec, credit: new Decimal(0), description: descBase },
              { accountCode: '1200', debit: new Decimal(0), credit: amtDec, description: descBase, partyId: partyCtx.partyId, partyLedgerId: partyCtx.partyLedgerId },
            ],
          },
          tx
        );
        for (const alloc of appliedInvoices) {
          await tx.receiptAllocation.create({
            data: {
              companyId,
              invoiceId: alloc.invoiceId,
              journalEntryId: je.id,
              amount: alloc.amount,
              allocationDate: new Date(),
              notes: `Tab payment collection (${descBase})`,
            },
          });
        }
        return { action: input.action, collected: amtDec.toNumber(), journalEntryNumber: je.entryNumber };
      }

      if (input.action === 'ADD_PAYABLE') {
        const partyCtx = await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, customer.id);
        await PartiesService.syncRolesAndLedgersInTx(tx, companyId, partyCtx.partyId, { ensureSupplier: true });
        let otherAcc = await tx.account.findUnique({ where: { companyId_code: { companyId, code: '6090' } } });
        if (!otherAcc) {
          otherAcc = await tx.account.create({
            data: {
              companyId,
              code: '6090',
              name: 'Other Expenses',
              category: AccountCategory.EXPENSE,
              normalBalance: NormalBalance.DEBIT,
              isSystem: false,
            },
          });
        }
        const updatedCustomer = await tx.customer.update({
          where: { id: customer.id },
          data: { payablesBalance: { increment: amtDec.toNumber() } },
        });
        const je = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `Payable recorded to ${customer.name}: ${descBase}`,
            referenceType: 'CUSTOMER_PAYABLE',
            referenceId: customer.id,
            lines: [
              { accountCode: '6090', debit: amtDec, credit: new Decimal(0), description: descBase },
              { accountCode: '2010', debit: new Decimal(0), credit: amtDec, description: descBase, partyId: partyCtx.partyId },
            ],
          },
          tx
        );
        return { action: input.action, customer: updatedCustomer, journalEntryNumber: je.entryNumber };
      }

      // SETTLE_PAYABLE
      const partyCtx = await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, customer.id);
      await PartiesService.syncRolesAndLedgersInTx(tx, companyId, partyCtx.partyId, { ensureSupplier: true });
      const currentPayable = new Decimal(customer.payablesBalance.toString());
      if (amtDec.gt(currentPayable)) {
        throw new BadRequestError(
          `Settlement amount (${amtDec.toFixed(3)} BHD) exceeds customer payable balance (${currentPayable.toFixed(3)} BHD).`
        );
      }
      const nextPayable = BHDDecimal.roundBHD(currentPayable.sub(amtDec));
      const updatedCustomer = await tx.customer.update({
        where: { id: customer.id },
        data: { payablesBalance: nextPayable.toNumber() },
      });
      const je = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Payable settled to ${customer.name}`,
          referenceType: 'CUSTOMER_PAYABLE_SETTLED',
          referenceId: customer.id,
          lines: [
            { accountCode: '2010', debit: amtDec, credit: new Decimal(0), description: descBase, partyId: partyCtx.partyId },
            { accountCode: cashOrBankCode, debit: new Decimal(0), credit: amtDec, description: descBase },
          ],
        },
        tx
      );
      return { action: input.action, customer: updatedCustomer, journalEntryNumber: je.entryNumber };
    });
  }

  /**
   * Cancel an invoice:
   * - Retains sequential invoiceNumber with status CANCELLED (zero gap in numbering).
   * - Posts balanced reversing journal entries (DR Revenue, DR VAT, CR AR).
   * - Restores stock quantities for line items with products.
   * - Reverses applied payments if any.
   */
  static async cancelInvoice(companyId: string, userId: string, invoiceId: string, input?: CancelInvoiceInput) {
    return rawPrisma.$transaction(async (tx) => {
      const invoice = await tx.invoice.findFirst({
        where: { id: invoiceId, companyId },
        include: { lines: true, customer: true },
      });

      if (!invoice) {
        throw new NotFoundError('Invoice', invoiceId);
      }

      if (invoice.status === 'CANCELLED') {
        throw new BadRequestError(`Invoice ${invoice.invoiceNumber} is already cancelled.`);
      }

      const activeCreditsCount = await tx.creditNote.count({
        where: { companyId, invoiceId, status: { not: 'VOID' } },
      });
      if (activeCreditsCount > 0) {
        throw new BadRequestError(
          `Invoice ${invoice.invoiceNumber} has active Tax Credit Notes attached and cannot be cancelled directly.`
        );
      }

      const subtotal = new Decimal(invoice.subtotal.toString());
      const taxTotal = new Decimal(invoice.taxTotal.toString());
      const total = new Decimal(invoice.total.toString());
      const amountPaid = new Decimal(invoice.amountPaid.toString());
      const reason = input?.reason;

      const partyCtx = invoice.customerId
        ? await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, invoice.customerId)
        : null;

      // 1. Reversing Journal Entry for Invoice Creation:
      // DR 4010 (Sales Revenue), DR 2100 (VAT Output), CR 1200 (Accounts Receivable)
      const reversalLines: any[] = [];
      if (subtotal.gt(0)) {
        reversalLines.push({
          accountCode: '4010',
          debit: subtotal,
          credit: new Decimal(0),
          description: `Revenue reversal for cancelled invoice ${invoice.invoiceNumber}`,
        });
      }
      if (taxTotal.gt(0)) {
        reversalLines.push({
          accountCode: '2100',
          debit: taxTotal,
          credit: new Decimal(0),
          description: `VAT reversal for cancelled invoice ${invoice.invoiceNumber}`,
        });
      }
      reversalLines.push({
        accountCode: '1200',
        debit: new Decimal(0),
        credit: total,
        description: `AR write-off for cancelled invoice ${invoice.invoiceNumber}`,
        partyId: partyCtx?.partyId,
        partyLedgerId: partyCtx?.partyLedgerId,
      });

      const invReversalJe = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Cancellation of invoice ${invoice.invoiceNumber}${reason ? ` (${reason})` : ''}`,
          referenceType: 'INVOICE_CANCELLED',
          referenceId: invoice.id,
          lines: reversalLines,
        },
        tx
      );

      // 2. If payments were applied, reverse them against the exact Cash (1010) / Bank (1020) mix used
      let paymentReversalJeNumber: string | null = null;
      if (amountPaid.gt(0)) {
        const payJe = await InvoicingService.postInvoicePaymentReversalJournal(
          tx,
          companyId,
          userId,
          invoice.id,
          invoice.invoiceNumber,
          amountPaid,
          `Payment refund/reversal for cancelled invoice ${invoice.invoiceNumber}`,
          partyCtx?.partyId,
          partyCtx?.partyLedgerId
        );
        paymentReversalJeNumber = payJe.entryNumber;
        if (partyCtx) {
          await tx.receiptAllocation.create({
            data: {
              companyId,
              invoiceId: invoice.id,
              journalEntryId: payJe.id,
              amount: amountPaid.neg().toNumber(),
              allocationDate: new Date(),
              notes: `Reversal on invoice cancellation (${invoice.invoiceNumber})`,
            },
          });
        }
      }

      // 3. Restore inventory for any products attached to invoice lines
      for (const line of invoice.lines) {
        if (line.productId) {
          await tx.product.update({
            where: { id: line.productId },
            data: { stockQuantity: { increment: line.quantity } },
          });
        }
      }

      // 4. Update Invoice status to CANCELLED and zero out amountPaid
      const updated = await tx.invoice.update({
        where: { id: invoiceId },
        data: {
          status: 'CANCELLED',
          amountPaid: 0,
          notes: invoice.notes
            ? `${invoice.notes}\n[Cancelled: ${reason ?? 'User correction'}]`
            : `[Cancelled: ${reason ?? 'User correction'}]`,
        },
        include: {
          customer: true,
          lines: true,
        },
      });

      // 5. Audit log
      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'INVOICE_CANCELLED',
          entityType: 'Invoice',
          entityId: invoice.id,
          previousState: { status: invoice.status, total: invoice.total.toString(), amountPaid: invoice.amountPaid.toString() },
          newState: { status: 'CANCELLED', reason, reversalJournal: invReversalJe.entryNumber, paymentReversalJournal: paymentReversalJeNumber },
        },
      });

      return {
        ...updated,
        reversalJournalNumber: invReversalJe.entryNumber,
        paymentReversalJournalNumber: paymentReversalJeNumber,
      };
    });
  }

  /**
   * Edit an existing invoice:
   * - Recalculates subtotal, taxTotal, total with BHDDecimal.
   * - Adjusts stock levels for changed product quantities.
   * - Posts balanced ledger adjustment for delta difference.
   * - Supports reversing payments on edit if user chose that option.
   */
  static async updateInvoice(companyId: string, userId: string, invoiceId: string, input: UpdateInvoiceInput) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await tx.invoice.findFirst({
        where: { id: invoiceId, companyId },
        include: { lines: true, customer: true },
      });

      if (!existing) {
        throw new NotFoundError('Invoice', invoiceId);
      }

      if (existing.status === 'CANCELLED') {
        throw new BadRequestError(`Cancelled invoice ${existing.invoiceNumber} cannot be edited.`);
      }

      let newCustomerId = existing.customerId;
      if (input.customerId !== undefined) {
        if (input.customerId) {
          const cust = await tx.customer.findFirst({ where: { id: input.customerId, companyId } });
          if (!cust) throw new NotFoundError('Customer', input.customerId);
          newCustomerId = cust.id;
        } else {
          newCustomerId = null;
        }
      }

      let subtotal = new Decimal(existing.subtotal.toString());
      let taxTotal = new Decimal(existing.taxTotal.toString());
      let grandTotal = new Decimal(existing.total.toString());
      const prevPaid = new Decimal(existing.amountPaid.toString());
      let amountPaid = prevPaid;

      const activePartyCtx = newCustomerId
        ? await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, newCustomerId)
        : null;

      // If user selected reversePayments:
      let paymentReversalJeNumber: string | null = null;
      if (input.reversePayments && prevPaid.gt(0)) {
        const payJe = await InvoicingService.postInvoicePaymentReversalJournal(
          tx,
          companyId,
          userId,
          existing.id,
          existing.invoiceNumber,
          prevPaid,
          `Payment reversed during invoice ${existing.invoiceNumber} modification`,
          activePartyCtx?.partyId,
          activePartyCtx?.partyLedgerId
        );
        paymentReversalJeNumber = payJe.entryNumber;
        if (activePartyCtx) {
          await tx.receiptAllocation.create({
            data: {
              companyId,
              invoiceId: existing.id,
              journalEntryId: payJe.id,
              amount: prevPaid.neg().toNumber(),
              allocationDate: new Date(),
              notes: `Payment reversed on invoice edit (${existing.invoiceNumber})`,
            },
          });
        }
        amountPaid = new Decimal(0);
      }

      if (input.lines && input.lines.length > 0) {
        // Restore stock for old lines
        for (const oldLine of existing.lines) {
          if (oldLine.productId) {
            await tx.product.update({
              where: { id: oldLine.productId },
              data: { stockQuantity: { increment: oldLine.quantity } },
            });
          }
        }

        // Delete old lines
        await tx.invoiceLine.deleteMany({ where: { invoiceId } });

        // Calculate new totals
        subtotal = new Decimal(0);
        taxTotal = new Decimal(0);
        const newLinesData: any[] = [];

        for (const l of input.lines) {
          const qty = new Decimal(l.quantity);
          const price = new Decimal(l.unitPrice);
          const taxRate = new Decimal(l.taxRate ?? 0.10);
          const lineSub = BHDDecimal.roundBHD(qty.mul(price));
          const lineTax = BHDDecimal.roundBHD(lineSub.mul(taxRate));
          const lineTot = lineSub.add(lineTax);

          subtotal = subtotal.add(lineSub);
          taxTotal = taxTotal.add(lineTax);

          newLinesData.push({
            invoiceId,
            productId: l.productId,
            description: l.description,
            specifications: l.specifications || undefined,
            quantity: l.quantity,
            unitPrice: l.unitPrice,
            taxRate: l.taxRate ?? 0.10,
            taxAmount: lineTax.toNumber(),
            lineTotal: lineTot.toNumber(),
          });

          // Deduct stock for new product line
          if (l.productId) {
            await tx.product.update({
              where: { id: l.productId },
              data: { stockQuantity: { decrement: l.quantity } },
            });
          }
        }

        grandTotal = subtotal.add(taxTotal);
        await tx.invoiceLine.createMany({ data: newLinesData });

        // Post balancing journal entry for the difference between old and new
        const oldTotal = new Decimal(existing.total.toString());
        const oldSubtotal = new Decimal(existing.subtotal.toString());
        const oldTax = new Decimal(existing.taxTotal.toString());

        const deltaTotal = BHDDecimal.roundBHD(grandTotal.sub(oldTotal));
        const deltaSub = BHDDecimal.roundBHD(subtotal.sub(oldSubtotal));
        const deltaTax = BHDDecimal.roundBHD(taxTotal.sub(oldTax));

        if (!deltaTotal.isZero()) {
          const adjLines: any[] = [];
          if (deltaTotal.gt(0)) {
            adjLines.push({ accountCode: '1200', debit: deltaTotal, credit: new Decimal(0), description: `AR increase for edited ${existing.invoiceNumber}`, partyId: activePartyCtx?.partyId, partyLedgerId: activePartyCtx?.partyLedgerId });
            if (deltaSub.gt(0)) adjLines.push({ accountCode: '4010', debit: new Decimal(0), credit: deltaSub, description: `Revenue increase for edited ${existing.invoiceNumber}` });
            if (deltaTax.gt(0)) adjLines.push({ accountCode: '2100', debit: new Decimal(0), credit: deltaTax, description: `VAT output increase for edited ${existing.invoiceNumber}` });
          } else {
            const absTotal = deltaTotal.abs();
            const absSub = deltaSub.abs();
            const absTax = deltaTax.abs();
            if (absSub.gt(0)) adjLines.push({ accountCode: '4010', debit: absSub, credit: new Decimal(0), description: `Revenue reduction for edited ${existing.invoiceNumber}` });
            if (absTax.gt(0)) adjLines.push({ accountCode: '2100', debit: absTax, credit: new Decimal(0), description: `VAT reduction for edited ${existing.invoiceNumber}` });
            adjLines.push({ accountCode: '1200', debit: new Decimal(0), credit: absTotal, description: `AR reduction for edited ${existing.invoiceNumber}`, partyId: activePartyCtx?.partyId, partyLedgerId: activePartyCtx?.partyLedgerId });
          }

          await JournalService.postEntry(
            {
              companyId,
              userId,
              description: `Correction adjustment for invoice ${existing.invoiceNumber}`,
              referenceType: 'INVOICE_EDITED',
              referenceId: existing.id,
              lines: adjLines,
            },
            tx
          );
        }
      }

      const prevCredited = new Decimal(existing.creditedAmount.toString());
      if (grandTotal.lt(prevCredited)) {
        throw new BadRequestError(
          `Edited invoice total (${grandTotal.toFixed(3)} BHD) cannot be less than already credited amount (${prevCredited.toFixed(3)} BHD).`
        );
      }

      // Recompute status based on amountPaid + creditedAmount vs grandTotal
      let nextStatus = existing.status;
      if (amountPaid.add(prevCredited).greaterThanOrEqualTo(grandTotal) && grandTotal.gt(0)) {
        nextStatus = 'PAID';
      } else if (amountPaid.add(prevCredited).gt(0)) {
        nextStatus = 'PARTIALLY_PAID';
      } else {
        nextStatus = 'ISSUED';
      }

      const nextPaymentTerms =
        input.dueDate === null && input.paymentTerms === undefined
          ? 'NO_DUE_DATE'
          : input.paymentTerms !== undefined
            ? (input.paymentTerms || 'Due on Receipt')
            : undefined;

      const updated = await tx.invoice.update({
        where: { id: invoiceId },
        data: {
          customerId: newCustomerId,
          dueDate: input.dueDate ? new Date(input.dueDate) : undefined,
          subtotal: subtotal.toNumber(),
          taxTotal: taxTotal.toNumber(),
          total: grandTotal.toNumber(),
          amountPaid: amountPaid.toNumber(),
          status: nextStatus,
          notes: input.notes !== undefined ? input.notes : existing.notes,
          orderNumber: input.orderNumber !== undefined ? (input.orderNumber || null) : undefined,
          subject: input.subject !== undefined ? (input.subject || null) : undefined,
          paymentTerms: nextPaymentTerms,
          templateFamily: input.templateFamily !== undefined ? (input.templateFamily || 'APEX_MODERN') : undefined,
          isTaxInclusive: input.isTaxInclusive !== undefined ? input.isTaxInclusive : undefined,
          customerNotes: input.customerNotes !== undefined ? (input.customerNotes || null) : undefined,
          termsAndConditions: input.termsAndConditions !== undefined ? (input.termsAndConditions || null) : undefined,
        },
        include: {
          customer: true,
          lines: true,
        },
      });

      return {
        ...updated,
        paymentReversalJournalNumber: paymentReversalJeNumber,
      };
    });
  }

  /**
   * Shared helper: reverses an invoice's paid amount across the actual Cash (1010) /
   * Bank (1020) accounts credited/debited in prior `INVOICE_PAYMENT` journals so AR (1200) stays exact.
   */
  private static async postInvoicePaymentReversalJournal(
    tx: any,
    companyId: string,
    userId: string,
    invoiceId: string,
    invoiceNumber: string,
    amountToReverse: Decimal,
    description: string,
    partyId?: string,
    partyLedgerId?: string
  ) {
    const paymentJes = await tx.journalEntry.findMany({
      where: {
        companyId,
        referenceId: invoiceId,
        referenceType: { in: ['INVOICE_PAYMENT', 'INVOICE_PAYMENT_REVERSED'] },
      },
      include: {
        lines: { include: { account: { select: { code: true } } } },
      },
      orderBy: { createdAt: 'asc' },
    });

    let netCash = new Decimal(0);
    let netBank = new Decimal(0);
    for (const je of paymentJes) {
      for (const l of je.lines) {
        const code = l.account?.code;
        if (code === '1010') {
          netCash = netCash.add(new Decimal(l.debit.toString())).sub(new Decimal(l.credit.toString()));
        } else if (code === '1020') {
          netBank = netBank.add(new Decimal(l.debit.toString())).sub(new Decimal(l.credit.toString()));
        }
      }
    }

    let cashReversal = netCash.gt(0) ? Decimal.min(netCash, amountToReverse) : new Decimal(0);
    let bankReversal = BHDDecimal.roundBHD(amountToReverse.sub(cashReversal));
    if (netBank.gt(0) && bankReversal.gt(netBank)) {
      bankReversal = netBank;
      cashReversal = BHDDecimal.roundBHD(amountToReverse.sub(bankReversal));
    }

    const lines: any[] = [
      {
        accountCode: '1200',
        debit: amountToReverse,
        credit: new Decimal(0),
        description: `AR restore for payment reversal on ${invoiceNumber}`,
        partyId,
        partyLedgerId,
      },
    ];
    if (cashReversal.gt(0)) {
      lines.push({
        accountCode: '1010',
        debit: new Decimal(0),
        credit: cashReversal,
        description: `Cash payment reversal for ${invoiceNumber}`,
      });
    }
    if (bankReversal.gt(0)) {
      lines.push({
        accountCode: '1020',
        debit: new Decimal(0),
        credit: bankReversal,
        description: `Bank payment reversal for ${invoiceNumber}`,
      });
    }

    return JournalService.postEntry(
      {
        companyId,
        userId,
        description,
        referenceType: 'INVOICE_PAYMENT_REVERSED',
        referenceId: invoiceId,
        lines,
      },
      tx
    );
  }

  /**
   * Reverts recorded Cash/Bank payments on an invoice back to unpaid (ISSUED, or
   * PARTIALLY_PAID if credit notes are still applied) without losing lines or numbering.
   */
  static async revertInvoicePayment(
    companyId: string,
    userId: string,
    invoiceId: string,
    reason?: string
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await tx.invoice.findFirst({
        where: { id: invoiceId, companyId },
        include: { customer: true, lines: true },
      });

      if (!existing) {
        throw new NotFoundError('Invoice', invoiceId);
      }
      if (existing.status === 'CANCELLED') {
        throw new BadRequestError(`Cancelled invoice ${existing.invoiceNumber} cannot be reverted to unpaid.`);
      }

      const prevPaid = new Decimal(existing.amountPaid.toString());
      if (prevPaid.lte(0)) {
        throw new BadRequestError(`Invoice ${existing.invoiceNumber} has no recorded payments to revert.`);
      }

      const partyCtx = existing.customerId
        ? await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, existing.customerId)
        : null;

      const payJe = await InvoicingService.postInvoicePaymentReversalJournal(
        tx,
        companyId,
        userId,
        existing.id,
        existing.invoiceNumber,
        prevPaid,
        `Reverted payment for invoice ${existing.invoiceNumber}${reason ? `: ${reason}` : ''}`,
        partyCtx?.partyId,
        partyCtx?.partyLedgerId
      );

      if (partyCtx) {
        await tx.receiptAllocation.create({
          data: {
            companyId,
            invoiceId: existing.id,
            journalEntryId: payJe.id,
            amount: prevPaid.neg().toNumber(),
            allocationDate: new Date(),
            notes: `Payment reverted (${existing.invoiceNumber})`,
          },
        });
      }

      const credited = new Decimal((existing.creditedAmount ?? 0).toString());
      const nextStatus = credited.gt(0) ? 'PARTIALLY_PAID' : 'ISSUED';

      const updated = await tx.invoice.update({
        where: { id: invoiceId },
        data: {
          amountPaid: 0,
          status: nextStatus,
        },
        include: {
          customer: true,
          lines: true,
        },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'INVOICE_PAYMENT_REVERTED',
          entityType: 'Invoice',
          entityId: existing.id,
          previousState: { status: existing.status, amountPaid: prevPaid.toFixed(3) },
          newState: {
            status: nextStatus,
            amountPaid: '0.000',
            reason: reason ?? 'Reverted to unpaid',
            paymentReversalJournal: payJe.entryNumber,
          },
        },
      });

      return {
        ...updated,
        paymentReversalJournalNumber: payJe.entryNumber,
      };
    });
  }

  /**
   * Customer Statement of Accounts (SOA):
   * Computes opening balance before startDate, chronological debit/credit rows,
   * running balance, and closing balance.
   */
  static async getCustomerStatement(
    companyId: string,
    customerId: string,
    startDate?: string,
    endDate?: string
  ) {
    const customer = await rawPrisma.customer.findFirst({
      where: { id: customerId, companyId },
    });
    if (!customer) throw new NotFoundError('Customer', customerId);

    const start = startDate ? new Date(startDate) : new Date(0);
    const end = endDate ? new Date(endDate) : new Date('2099-12-31');

    // 1. Prior invoices, payments, and credit notes before startDate to calculate opening balance
    const [priorInvoices, priorCredits] = await Promise.all([
      rawPrisma.invoice.findMany({
        where: {
          companyId,
          customerId,
          status: { not: 'CANCELLED' },
          issueDate: { lt: start },
        },
        select: { total: true, amountPaid: true },
      }),
      rawPrisma.creditNote.findMany({
        where: {
          companyId,
          customerId,
          status: { not: 'VOID' },
          issueDate: { lt: start },
        },
        select: { totalAmount: true },
      }),
    ]);

    let openingBalance = new Decimal(0);
    for (const inv of priorInvoices) {
      const tot = new Decimal(inv.total.toString());
      const paid = new Decimal(inv.amountPaid.toString());
      openingBalance = openingBalance.add(tot.sub(paid));
    }
    for (const cn of priorCredits) {
      openingBalance = openingBalance.sub(new Decimal(cn.totalAmount.toString()));
    }

    // 2. Fetch period invoices and credit notes
    const [periodInvoices, periodCredits] = await Promise.all([
      rawPrisma.invoice.findMany({
        where: {
          companyId,
          customerId,
          issueDate: { gte: start, lte: end },
        },
        include: { lines: true },
        orderBy: { issueDate: 'asc' },
      }),
      rawPrisma.creditNote.findMany({
        where: {
          companyId,
          customerId,
          issueDate: { gte: start, lte: end },
        },
        orderBy: { issueDate: 'asc' },
      }),
    ]);

    let runningBalance = openingBalance;
    let totalInvoiced = new Decimal(0);
    let totalPaid = new Decimal(0);

    const rawEvents: Array<{
      sortTime: number;
      date: string;
      type: string;
      reference: string;
      description: string;
      debit: number;
      credit: number;
      delta: Decimal;
      status: string;
      isPayment?: boolean;
      isInvoiced?: boolean;
    }> = [];

    for (const inv of periodInvoices) {
      const invTotal = new Decimal(inv.total.toString());
      const invPaid = new Decimal(inv.amountPaid.toString());
      const ts = inv.issueDate.getTime();

      if (inv.status === 'CANCELLED') {
        rawEvents.push({
          sortTime: ts,
          date: inv.issueDate.toISOString(),
          type: 'INVOICE_CANCELLED',
          reference: inv.invoiceNumber,
          description: `Invoice ${inv.invoiceNumber} (Cancelled)`,
          debit: 0,
          credit: 0,
          delta: new Decimal(0),
          status: 'CANCELLED',
        });
      } else {
        rawEvents.push({
          sortTime: ts,
          date: inv.issueDate.toISOString(),
          type: 'INVOICE',
          reference: inv.invoiceNumber,
          description: `Tax Invoice ${inv.invoiceNumber}`,
          debit: BHDDecimal.roundBHD(invTotal).toNumber(),
          credit: 0,
          delta: invTotal,
          status: inv.status,
          isInvoiced: true,
        });

        if (invPaid.gt(0)) {
          rawEvents.push({
            sortTime: ts + 1,
            date: inv.issueDate.toISOString(),
            type: 'PAYMENT',
            reference: `PAY-${inv.invoiceNumber}`,
            description: `Payment received for ${inv.invoiceNumber}`,
            debit: 0,
            credit: BHDDecimal.roundBHD(invPaid).toNumber(),
            delta: invPaid.neg(),
            status: 'COMPLETED',
            isPayment: true,
          });
        }
      }
    }

    for (const cn of periodCredits) {
      const cnTotal = new Decimal(cn.totalAmount.toString());
      const ts = cn.issueDate.getTime() + 2;
      if (cn.status === 'VOID') {
        rawEvents.push({
          sortTime: ts,
          date: cn.issueDate.toISOString(),
          type: 'CREDIT_NOTE_VOID',
          reference: cn.creditNoteNumber,
          description: `Credit Note ${cn.creditNoteNumber} (Void)`,
          debit: 0,
          credit: 0,
          delta: new Decimal(0),
          status: 'VOID',
        });
      } else {
        rawEvents.push({
          sortTime: ts,
          date: cn.issueDate.toISOString(),
          type: 'CREDIT_NOTE',
          reference: cn.creditNoteNumber,
          description: `Tax Credit Note ${cn.creditNoteNumber}${cn.reason ? ` (${cn.reason})` : ''}`,
          debit: 0,
          credit: BHDDecimal.roundBHD(cnTotal).toNumber(),
          delta: cnTotal.neg(),
          status: cn.status,
          isPayment: true,
        });
      }
    }

    rawEvents.sort((a, b) => a.sortTime - b.sortTime);

    const transactions = rawEvents.map((ev) => {
      runningBalance = runningBalance.add(ev.delta);
      if (ev.isInvoiced) totalInvoiced = totalInvoiced.add(ev.debit);
      if (ev.isPayment) totalPaid = totalPaid.add(ev.credit);
      return {
        date: ev.date,
        type: ev.type,
        reference: ev.reference,
        description: ev.description,
        debit: ev.debit,
        credit: ev.credit,
        runningBalance: BHDDecimal.roundBHD(runningBalance).toNumber(),
        status: ev.status,
      };
    });

    return {
      customer: {
        id: customer.id,
        name: customer.name,
        category: customer.category,
        phone: customer.phone,
        email: customer.email,
        crNumber: customer.crNumber,
        vatNumber: customer.vatNumber,
        address: customer.address,
      },
      period: {
        startDate: startDate ?? null,
        endDate: endDate ?? null,
      },
      openingBalance: BHDDecimal.roundBHD(openingBalance).toNumber(),
      totalInvoiced: BHDDecimal.roundBHD(totalInvoiced).toNumber(),
      totalPaid: BHDDecimal.roundBHD(totalPaid).toNumber(),
      closingBalance: BHDDecimal.roundBHD(runningBalance).toNumber(),
      transactions,
    };
  }

  /**
   * Explicitly sets or updates an invoice due date (especially for legacy NO_DUE_DATE invoices)
   * without touching monetary totals or GL journal entries.
   */
  static async setInvoiceDueDate(
    companyId: string,
    userId: string,
    invoiceId: string,
    dueDate: Date,
    paymentTerms?: string
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const existing = await tx.invoice.findFirst({ where: { id: invoiceId, companyId } });
      if (!existing) throw new NotFoundError('Invoice', invoiceId);
      if (existing.status === 'CANCELLED') {
        throw new BadRequestError(`Cancelled invoice ${existing.invoiceNumber} cannot be modified.`);
      }

      const nextTerms =
        paymentTerms && paymentTerms.trim().length > 0
          ? paymentTerms.trim()
          : existing.paymentTerms === 'NO_DUE_DATE'
            ? 'Custom Due Date'
            : existing.paymentTerms;

      const updated = await tx.invoice.update({
        where: { id: invoiceId },
        data: { dueDate, paymentTerms: nextTerms },
        include: { customer: true, lines: true },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'INVOICE_DUE_DATE_UPDATED',
          entityType: 'Invoice',
          entityId: invoiceId,
          previousState: { dueDate: existing.dueDate, paymentTerms: existing.paymentTerms },
          newState: { dueDate: updated.dueDate, paymentTerms: updated.paymentTerms },
        },
      });

      return updated;
    });
  }
}
