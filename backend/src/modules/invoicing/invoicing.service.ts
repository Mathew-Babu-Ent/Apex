import Decimal from 'decimal.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { TransactionEngine } from '../transactions/transaction.engine.js';
import { CreateInvoiceInput, UpdateInvoiceStatusInput, CreateCustomerInput } from './invoicing.schemas.js';

export class InvoicingService {
  /**
   * Concurrency-safe atomic generation of sequential gapless invoice number.
   * e.g. "INV-2026-0001"
   */
  static async getNextInvoiceNumber(companyId: string, tx = rawPrisma): Promise<string> {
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
   * Create a Bahrain NBR-Compliant Tax Invoice and automatically link to Accounts Receivable.
   */
  static async createInvoice(companyId: string, userId: string, input: CreateInvoiceInput) {
    const customer = await rawPrisma.customer.findFirst({
      where: { id: input.customerId, companyId },
    });

    if (!customer) {
      throw new NotFoundError('Customer', input.customerId);
    }

    // Verify optional sale & product foreign keys belong to the same tenant.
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
      const invoiceNumber = await this.getNextInvoiceNumber(companyId, tx as any);

      // Create Invoice
      const invoice = await tx.invoice.create({
        data: {
          companyId,
          saleId: input.saleId,
          customerId: input.customerId,
          invoiceNumber,
          issueDate: new Date(),
          dueDate: new Date(input.dueDate),
          subtotal: subtotal.toNumber(),
          taxTotal: taxTotal.toNumber(),
          total: grandTotal.toNumber(),
          amountPaid: 0,
          status: 'ISSUED',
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

      // Post to General Ledger via Transaction Engine:
      // Debit Accounts Receivable (1200), Credit Sales (4010), Credit VAT Output (2100)
      const journalEntry = await TransactionEngine.executeTransaction(
        'SALE_CREDIT',
        {
          companyId,
          userId,
          referenceId: invoice.id,
          referenceNumber: invoiceNumber,
          description: `Tax Invoice ${invoiceNumber} issued to ${customer.name}`,
          subtotal,
          taxAmount: taxTotal,
          totalAmount: grandTotal,
          customerId: customer.id,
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
   * Update invoice payment status.
   */
  static async updateInvoiceStatus(
    companyId: string,
    invoiceId: string,
    input: UpdateInvoiceStatusInput
  ) {
    const invoice = await rawPrisma.invoice.findFirst({
      where: { id: invoiceId, companyId },
    });

    if (!invoice) {
      throw new NotFoundError('Invoice', invoiceId);
    }

    if (invoice.status === 'CANCELLED') {
      throw new BadRequestError(`Cancelled invoice ${invoice.invoiceNumber} cannot be modified.`);
    }

    const total = new Decimal(invoice.total.toString());
    const amountPaid =
      input.amountPaid !== undefined
        ? BHDDecimal.roundBHD(input.amountPaid)
        : input.status === 'PAID'
        ? total
        : new Decimal(invoice.amountPaid.toString());

    if (amountPaid.lessThan(0)) {
      throw new BadRequestError('Paid amount cannot be negative.');
    }

    if (amountPaid.greaterThan(total)) {
      throw new BadRequestError(
        `Paid amount (${amountPaid.toFixed(3)} BHD) cannot exceed invoice total (${total.toFixed(3)} BHD).`
      );
    }

    let computedStatus = input.status;
    if (amountPaid.greaterThanOrEqualTo(total)) {
      computedStatus = 'PAID';
    } else if (amountPaid.greaterThan(0)) {
      computedStatus = 'PARTIALLY_PAID';
    }

    const updated = await rawPrisma.invoice.update({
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

    return updated;
  }

  /**
   * List invoices with filtering.
   */
  static async listInvoices(
    companyId: string,
    status?: string,
    customerId?: string,
    limit = 50,
    offset = 0
  ) {
    const [invoices, total] = await Promise.all([
      rawPrisma.invoice.findMany({
        where: {
          companyId,
          ...(status ? { status: status as any } : {}),
          ...(customerId ? { customerId } : {}),
        },
        include: {
          customer: {
            select: { id: true, name: true, vatNumber: true },
          },
          _count: {
            select: { lines: true },
          },
        },
        orderBy: { issueDate: 'desc' },
        take: limit,
        skip: offset,
      }),
      rawPrisma.invoice.count({
        where: {
          companyId,
          ...(status ? { status: status as any } : {}),
          ...(customerId ? { customerId } : {}),
        },
      }),
    ]);

    return { total, limit, offset, invoices };
  }

  /**
   * Customer Management
   */
  static async createCustomer(companyId: string, input: CreateCustomerInput) {
    return rawPrisma.customer.create({
      data: {
        companyId,
        name: input.name,
        email: input.email,
        phone: input.phone,
        crNumber: input.crNumber,
        vatNumber: input.vatNumber,
        address: input.address,
      },
    });
  }

  static async listCustomers(companyId: string, search?: string) {
    return rawPrisma.customer.findMany({
      where: {
        companyId,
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
    });
  }
}
