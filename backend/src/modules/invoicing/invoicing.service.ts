import Decimal from 'decimal.js';
import { AccountCategory, NormalBalance, Prisma } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { JournalService } from '../accounting/journal.service.js';
import { TransactionEngine } from '../transactions/transaction.engine.js';
import {
  CreateCustomerInput,
  CreateInvoiceInput,
  CustomerTabTransactionInput,
  UpdateCustomerInput,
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
  static async createInvoice(companyId: string, userId: string, input: CreateInvoiceInput) {
    if (input.saleId) {
      await assertTenantOwned(
        rawPrisma.sale.findFirst({ where: { id: input.saleId, companyId } }),
        'Sale',
        input.saleId
      );
    }

    const lineProductIds = Array.from(
      new Set(input.lines.map((l) => l.productId).filter((id): id is string => Boolean(id)))
    );
    if (lineProductIds.length > 0) {
      const tenantProducts = await rawPrisma.product.findMany({
        where: { id: { in: lineProductIds }, companyId },
        select: { id: true },
      });
      const validSet = new Set(tenantProducts.map((p) => p.id));
      const invalidId = lineProductIds.find((id) => !validSet.has(id));
      if (invalidId) {
        throw new NotFoundError('Product', invalidId);
      }
    }

    return rawPrisma.$transaction(async (tx) => {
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
          quantity: qty.toNumber(),
          unitPrice: unitPrice.toNumber(),
          taxRate: taxRate.toNumber(),
          taxAmount: lineTax.toNumber(),
          lineTotal: lineTotal.toNumber(),
        });
      }

      const grandTotal = subtotal.add(taxTotal);
      const invoiceNumber = await this.getNextInvoiceNumber(companyId, tx);

      const invoice = await tx.invoice.create({
        data: {
          companyId,
          saleId: input.saleId,
          customerId: customer?.id ?? undefined,
          invoiceNumber,
          invoiceType: 'SALES',
          issueDate: new Date(),
          dueDate: new Date(input.dueDate),
          subtotal: subtotal.toNumber(),
          taxTotal: taxTotal.toNumber(),
          total: grandTotal.toNumber(),
          amountPaid: 0,
          status: 'ISSUED',
          notes: input.notes,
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
        },
        1,
        tx
      );

      return {
        ...invoice,
        journalEntryNumber: journalEntry.entryNumber,
      };
    });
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
    const balanceDue = total.sub(paid);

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
      const amountPaid =
        input.amountPaid !== undefined
          ? BHDDecimal.roundBHD(input.amountPaid)
          : input.status === 'PAID'
            ? total
            : prevPaid;

      if (amountPaid.lessThan(0)) {
        throw new BadRequestError('Paid amount cannot be negative.');
      }

      if (amountPaid.greaterThan(total)) {
        throw new BadRequestError(
          `Paid amount (${amountPaid.toFixed(3)} BHD) cannot exceed invoice total (${total.toFixed(3)} BHD).`
        );
      }

      let computedStatus = input.status;
      if (input.status !== 'CANCELLED') {
        if (amountPaid.greaterThanOrEqualTo(total)) {
          computedStatus = 'PAID';
        } else if (amountPaid.greaterThan(0)) {
          computedStatus = 'PARTIALLY_PAID';
        }
      }

      const deltaPaid = BHDDecimal.roundBHD(amountPaid.sub(prevPaid));
      let paymentJournalNumber: string | null = null;
      if (deltaPaid.gt(0) && input.status !== 'CANCELLED') {
        const customerName = invoice.customer?.name || 'Customer';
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
        categoryLabel: 'Purchases / Supplier Bill',
        partyName: bill.supplier.name,
        customer: { id: bill.supplierId, name: bill.supplier.name },
        issueDate: bill.billDate,
        dueDate: bill.dueDate,
        subtotal: bill.subtotal,
        taxTotal: bill.taxAmount,
        total: bill.totalAmount,
        amountPaid: bill.paidAmount,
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
    return rawPrisma.customer.create({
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
  }

  static async updateCustomer(companyId: string, customerId: string, input: UpdateCustomerInput) {
    const existing = await rawPrisma.customer.findFirst({ where: { id: customerId, companyId } });
    if (!existing) throw new NotFoundError('Customer', customerId);

    return rawPrisma.customer.update({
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
  }

  static async listCustomers(companyId: string, search?: string, category?: string) {
    const [customers, openInvoices] = await Promise.all([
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
        select: { customerId: true, total: true, amountPaid: true },
      }),
    ]);

    const receivablesMap = new Map<string, Decimal>();
    for (const inv of openInvoices) {
      if (!inv.customerId) continue;
      const due = new Decimal(inv.total.toString()).sub(new Decimal(inv.amountPaid.toString()));
      if (due.gt(0)) {
        receivablesMap.set(
          inv.customerId,
          (receivablesMap.get(inv.customerId) ?? new Decimal(0)).add(due)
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
        const due = new Decimal(inv.total.toString()).sub(new Decimal(inv.amountPaid.toString()));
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

        const je = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `Customer Tab charge (${invoiceNumber}): ${customer.name}`,
            referenceType: 'CUSTOMER_TAB',
            referenceId: invoice.id,
            lines: [
              { accountCode: '1200', debit: amtDec, credit: new Decimal(0), description: descBase },
              { accountCode: '4010', debit: new Decimal(0), credit: amtDec, description: descBase },
            ],
          },
          tx
        );
        return { action: input.action, invoice, journalEntryNumber: je.entryNumber };
      }

      if (input.action === 'COLLECT_PAYMENT') {
        // Apply received payment across oldest unpaid invoices FIFO
        const unpaid = await tx.invoice.findMany({
          where: {
            companyId,
            customerId: customer.id,
            status: { in: ['ISSUED', 'PARTIALLY_PAID', 'OVERDUE'] },
          },
          orderBy: { issueDate: 'asc' },
        });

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
              { accountCode: '1200', debit: new Decimal(0), credit: amtDec, description: descBase },
            ],
          },
          tx
        );
        return { action: input.action, collected: amtDec.toNumber(), journalEntryNumber: je.entryNumber };
      }

      if (input.action === 'ADD_PAYABLE') {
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
              { accountCode: '2010', debit: new Decimal(0), credit: amtDec, description: descBase },
            ],
          },
          tx
        );
        return { action: input.action, customer: updatedCustomer, journalEntryNumber: je.entryNumber };
      }

      // SETTLE_PAYABLE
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
            { accountCode: '2010', debit: amtDec, credit: new Decimal(0), description: descBase },
            { accountCode: cashOrBankCode, debit: new Decimal(0), credit: amtDec, description: descBase },
          ],
        },
        tx
      );
      return { action: input.action, customer: updatedCustomer, journalEntryNumber: je.entryNumber };
    });
  }
}
