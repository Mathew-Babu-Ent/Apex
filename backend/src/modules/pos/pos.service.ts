import Decimal from 'decimal.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import {
  BadRequestError,
  ConflictError,
  ForbiddenError,
  NotFoundError,
} from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned, clampPagination } from '../../core/security/security.middleware.js';
import { TransactionEngine } from '../transactions/transaction.engine.js';
import { OpenSessionInput, CloseSessionInput, CheckoutInput } from './pos.schemas.js';

export class PosService {
  /**
   * Open a cashier register shift with starting cash float.
   */
  static async openSession(companyId: string, cashierId: string, input: OpenSessionInput) {
    const existing = await rawPrisma.posSession.findFirst({
      where: { companyId, cashierId, status: 'OPEN' },
    });

    if (existing) {
      return existing; // Idempotent return of active session
    }

    const openingFloat = BHDDecimal.roundBHD(input.openingFloat);

    const session = await rawPrisma.posSession.create({
      data: {
        companyId,
        cashierId,
        openingFloat: openingFloat.toNumber(),
        status: 'OPEN',
      },
    });

    return session;
  }

  /**
   * Close a cashier register shift and reconcile drawer cash.
   * Only the cashier who opened the shift or an authorized supervisor may close it.
   */
  static async closeSession(
    companyId: string,
    sessionId: string,
    cashierId: string,
    input: CloseSessionInput,
    allowSupervisorOverride = false
  ) {
    return rawPrisma.$transaction(async (tx) => {
      const session = await tx.posSession.findFirst({
        where: { id: sessionId, companyId },
        include: {
          sales: {
            include: {
              payments: true,
            },
          },
        },
      });

      if (!session) {
        throw new NotFoundError('POS Register Session', sessionId);
      }

      if (session.cashierId !== cashierId && !allowSupervisorOverride) {
        throw new ForbiddenError(
          'Access denied: only the cashier who opened this register shift or a supervisor can close this cash drawer.'
        );
      }

      if (session.status === 'CLOSED') {
        throw new BadRequestError('This register session has already been closed.');
      }

      const openingFloat = new Decimal(session.openingFloat.toString());
      const closingCounted = BHDDecimal.roundBHD(input.closingCash);

      // Sum all cash payments received during this session
      let cashSalesTotal = new Decimal(0);
      for (const sale of session.sales) {
        if (sale.status === 'COMPLETED') {
          for (const payment of sale.payments) {
            if (payment.paymentMethod === 'CASH') {
              cashSalesTotal = cashSalesTotal.add(new Decimal(payment.amount.toString()));
            }
          }
        }
      }

      const expectedCash = openingFloat.add(cashSalesTotal);
      const cashDifference = closingCounted.sub(expectedCash);

      const closed = await tx.posSession.update({
        where: { id: sessionId },
        data: {
          closingCash: closingCounted.toNumber(),
          expectedCash: expectedCash.toNumber(),
          cashDifference: cashDifference.toNumber(),
          status: 'CLOSED',
          closedAt: new Date(),
        },
      });

      return {
        sessionId: closed.id,
        openingFloat: openingFloat.toNumber(),
        cashSalesTotal: cashSalesTotal.toNumber(),
        expectedCash: expectedCash.toNumber(),
        closingCountedCash: closingCounted.toNumber(),
        discrepancy: cashDifference.toNumber(),
        isBalanced: cashDifference.equals(0),
        status: closed.status,
      };
    });
  }

  /**
   * Concurrency-safe atomic generation of sequential receipt number.
   * e.g. "REC-2026-0001"
   */
  static async getNextReceiptNumber(companyId: string, tx = rawPrisma): Promise<string> {
    const currentYear = new Date().getFullYear();

    const sequence = await tx.documentSequence.upsert({
      where: {
        companyId_docType_year: {
          companyId,
          docType: 'RECEIPT',
          year: currentYear,
        },
      },
      update: {
        currentValue: { increment: 1 },
      },
      create: {
        companyId,
        docType: 'RECEIPT',
        year: currentYear,
        currentValue: 1,
      },
    });

    const padded = sequence.currentValue.toString().padStart(4, '0');
    return `REC-${currentYear}-${padded}`;
  }

  /**
   * Atomic POS Checkout Pipeline with Idempotency, Inventory Relief, and Accounting integration.
   */
  static async checkout(
    companyId: string,
    cashierId: string,
    input: CheckoutInput,
    idempotencyKey?: string
  ) {
    // 1. Idempotency Check: Return cached sale if already executed
    if (idempotencyKey) {
      const cached = await rawPrisma.idempotencyRecord.findUnique({
        where: {
          companyId_idempotencyKey: {
            companyId,
            idempotencyKey,
          },
        },
      });

      if (cached) {
        return cached.responseBody;
      }
    }

    return rawPrisma.$transaction(async (tx) => {
      // 1b. Verify optional foreign keys belong to this tenant (prevents cross-tenant IDOR).
      if (input.sessionId) {
        const session = await assertTenantOwned(
          tx.posSession.findFirst({ where: { id: input.sessionId, companyId } }),
          'POS Register Session',
          input.sessionId
        );
        if (session.status !== 'OPEN') {
          throw new BadRequestError('Cannot attach checkout to a closed POS register session.');
        }
      }

      if (input.customerId) {
        await assertTenantOwned(
          tx.customer.findFirst({ where: { id: input.customerId, companyId } }),
          'Customer',
          input.customerId
        );
      }

      const hasTabPayment = input.payments.some((p) => p.method === 'CREDIT');
      if (hasTabPayment && !input.customerId) {
        throw new BadRequestError('Please select a Customer to put a POS sale on a Tab (credit).');
      }

      // 2. Fetch unique products within this company
      const uniqueProductIds = Array.from(new Set(input.items.map((i) => i.productId)));
      const products = await tx.product.findMany({
        where: { id: { in: uniqueProductIds }, companyId, isActive: true },
      });

      if (products.length !== uniqueProductIds.length) {
        throw new BadRequestError('One or more selected items are invalid or no longer active in catalog.');
      }

      const productMap = new Map(products.map((p) => [p.id, p]));
      const remainingStockMap = new Map(
        products.map((p) => [p.id, new Decimal(p.stockQuantity.toString())])
      );

      let runningSubtotal = new Decimal(0);
      let runningTaxTotal = new Decimal(0);
      let runningCogsTotal = new Decimal(0);

      const computedLines = [];

      // 3. Validate stock (even across duplicate SKU lines) and compute item line totals
      for (const item of input.items) {
        const prod = productMap.get(item.productId)!;
        const qty = new Decimal(item.quantity);
        const remainingStock = remainingStockMap.get(item.productId)!;
        const costPrice = new Decimal(prod.purchaseCost.toString());
        const unitPrice = new Decimal(prod.sellingPrice.toString());
        const lineDiscount = item.discount ? BHDDecimal.roundBHD(item.discount) : new Decimal(0);
        const taxRate = new Decimal(prod.taxRate.toString());

        // Overselling check
        if (remainingStock.lessThan(qty)) {
          throw new BadRequestError(
            `Insufficient stock for '${prod.name}'. Requested: ${qty.toString()}, Available: ${remainingStock.toString()}`
          );
        }
        remainingStockMap.set(item.productId, remainingStock.sub(qty));

        const netLineSubtotal = BHDDecimal.roundBHD(unitPrice.mul(qty).sub(lineDiscount));
        const lineTax = BHDDecimal.roundBHD(netLineSubtotal.mul(taxRate));
        const lineTotal = netLineSubtotal.add(lineTax);
        const lineCogs = BHDDecimal.roundBHD(costPrice.mul(qty));

        runningSubtotal = runningSubtotal.add(netLineSubtotal);
        runningTaxTotal = runningTaxTotal.add(lineTax);
        runningCogsTotal = runningCogsTotal.add(lineCogs);

        computedLines.push({
          productId: prod.id,
          productName: prod.name,
          quantity: qty,
          unitPrice,
          costPrice,
          discount: lineDiscount,
          taxRate,
          taxAmount: lineTax,
          lineTotal,
          lineCogs,
        });
      }

      const overallDiscount = input.discountTotal ? BHDDecimal.roundBHD(input.discountTotal) : new Decimal(0);
      const grandSubtotal = runningSubtotal.sub(overallDiscount);
      const grandTotal = grandSubtotal.add(runningTaxTotal);

      // 4. Validate Split Payments match grand total
      let paymentSum = new Decimal(0);
      let primaryPaymentMethod = 'CASH';

      for (const p of input.payments) {
        const amt = BHDDecimal.roundBHD(p.amount);
        paymentSum = paymentSum.add(amt);
        primaryPaymentMethod = p.method;
      }

      if (!paymentSum.equals(grandTotal)) {
        throw new BadRequestError(
          `Payment amount mismatch. Total Due: ${grandTotal.toFixed(3)} BHD, Total Paid: ${paymentSum.toFixed(3)} BHD.`
        );
      }

      // 5. Generate Receipt Number
      const receiptNumber = await this.getNextReceiptNumber(companyId, tx as any);

      // 6. Insert Sale Header
      const sale = await tx.sale.create({
        data: {
          companyId,
          sessionId: input.sessionId,
          customerId: input.customerId,
          receiptNumber,
          subtotal: grandSubtotal.toNumber(),
          discountTotal: overallDiscount.toNumber(),
          taxTotal: runningTaxTotal.toNumber(),
          total: grandTotal.toNumber(),
          status: 'COMPLETED',
          cashierId,
          idempotencyKey,
        },
      });

      // 7. Insert Sale Lines, Decrement Stock & Record Stock Movements
      for (const line of computedLines) {
        await tx.saleLine.create({
          data: {
            saleId: sale.id,
            productId: line.productId,
            quantity: line.quantity.toNumber(),
            unitPrice: line.unitPrice.toNumber(),
            costPrice: line.costPrice.toNumber(),
            discount: line.discount.toNumber(),
            taxRate: line.taxRate.toNumber(),
            taxAmount: line.taxAmount.toNumber(),
            lineTotal: line.lineTotal.toNumber(),
          },
        });

        // Decrement product inventory
        await tx.product.update({
          where: { id: line.productId },
          data: {
            stockQuantity: { decrement: line.quantity.toNumber() },
          },
        });

        // Record immutable stock movement
        await tx.stockMovement.create({
          data: {
            companyId,
            productId: line.productId,
            movementType: 'POS_SALE',
            quantity: line.quantity.negated().toNumber(), // Negative quantity for sales
            costPerUnit: line.costPrice.toNumber(),
            totalCost: line.lineCogs.toNumber(),
            referenceId: sale.id,
            createdById: cashierId,
          },
        });
      }

      // 8. Insert Payments
      for (const p of input.payments) {
        await tx.salePayment.create({
          data: {
            saleId: sale.id,
            paymentMethod: p.method,
            amount: BHDDecimal.roundBHD(p.amount).toNumber(),
            reference: p.reference,
          },
        });
      }

      // 9. Route through Central Transaction Engine to post balanced double-entry Journal Entry
      const paymentAccountCode =
        primaryPaymentMethod === 'CASH'
          ? '1010'
          : primaryPaymentMethod === 'CREDIT'
            ? '1200'
            : '1020';
      const paymentLines = input.payments.map((p) => ({
        accountCode:
          p.method === 'CASH' ? '1010' : p.method === 'CREDIT' ? '1200' : '1020',
        amount: new Decimal(p.amount),
      }));

      const journalEntry = await TransactionEngine.executeTransaction(
        'SALE_CASH',
        {
          companyId,
          userId: cashierId,
          referenceId: sale.id,
          referenceNumber: receiptNumber,
          description: `POS Checkout ${receiptNumber}`,
          subtotal: grandSubtotal,
          taxAmount: runningTaxTotal,
          totalAmount: grandTotal,
          costOfGoodsSold: runningCogsTotal,
          paymentAccountCode,
          paymentLines,
        },
        1,
        tx
      );

      // 9b. Persist matching Sales Invoice record so every POS checkout appears immediately in Invoices/Billing & Customer Tabs
      const creditPaidDec = input.payments
        .filter((p) => p.method === 'CREDIT')
        .reduce((acc, p) => acc.add(BHDDecimal.roundBHD(p.amount)), new Decimal(0));
      const immediatePaidDec = grandTotal.sub(creditPaidDec);
      const invoiceStatus = creditPaidDec.lte(0)
        ? 'PAID'
        : immediatePaidDec.gt(0)
          ? 'PARTIALLY_PAID'
          : 'ISSUED';

      const posInvoice = await tx.invoice.create({
        data: {
          companyId,
          saleId: sale.id,
          customerId: input.customerId ?? undefined,
          invoiceNumber: receiptNumber,
          invoiceType: 'SALES',
          issueDate: new Date(),
          dueDate: new Date(),
          subtotal: grandSubtotal.toNumber(),
          taxTotal: runningTaxTotal.toNumber(),
          total: grandTotal.toNumber(),
          amountPaid: immediatePaidDec.toNumber(),
          status: invoiceStatus,
          notes: hasTabPayment ? 'POS Sale (Customer Tab)' : 'POS Receipt',
          lines: {
            create: computedLines.map((l) => ({
              productId: l.productId,
              description: l.productName,
              quantity: l.quantity.toNumber(),
              unitPrice: l.unitPrice.toNumber(),
              taxRate: l.taxRate.toNumber(),
              taxAmount: l.taxAmount.toNumber(),
              lineTotal: l.lineTotal.toNumber(),
            })),
          },
        },
      });

      // 10. Record Outbox Event for async receipt sending/printing
      await tx.outboxEvent.create({
        data: {
          companyId,
          eventType: 'POS_RECEIPT_GENERATED',
          payload: {
            saleId: sale.id,
            invoiceId: posInvoice.id,
            receiptNumber,
            total: grandTotal.toNumber(),
            cashierId,
          },
        },
      });

      const responsePayload = {
        saleId: sale.id,
        invoiceId: posInvoice.id,
        saleNumber: sale.receiptNumber,
        receiptNumber: sale.receiptNumber,
        subtotal: sale.subtotal,
        taxTotal: sale.taxTotal,
        total: sale.total,
        status: sale.status,
        createdAt: sale.createdAt,
        itemsCount: computedLines.length,
        journalEntryNumber: journalEntry.entryNumber,
        payments: input.payments,
      };

      // 11. Cache response in Idempotency store
      if (idempotencyKey) {
        await tx.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey,
            requestPath: '/api/v1/pos/checkout',
            responseCode: 201,
            responseBody: responsePayload as any,
          },
        });
      }

      return responsePayload;
    });
  }

  /**
   * List past sales.
   */
  static async listSales(companyId: string, limit = 50, offset = 0) {
    const bounded = clampPagination(limit, offset);
    const [sales, total] = await Promise.all([
      rawPrisma.sale.findMany({
        where: { companyId },
        include: {
          lines: {
            include: {
              product: {
                select: { name: true, sku: true },
              },
            },
          },
          payments: true,
          cashier: {
            select: { id: true, fullName: true },
          },
        },
        orderBy: { createdAt: 'desc' },
        take: bounded.limit,
        skip: bounded.offset,
      }),
      rawPrisma.sale.count({ where: { companyId } }),
    ]);

    return { total, limit: bounded.limit, offset: bounded.offset, sales };
  }

  /**
   * Get single sale by ID.
   */
  static async getSaleById(companyId: string, saleId: string) {
    const sale = await rawPrisma.sale.findFirst({
      where: { id: saleId, companyId },
      include: {
        lines: {
          include: {
            product: true,
          },
        },
        payments: true,
        cashier: {
          select: { id: true, fullName: true, email: true },
        },
        customer: true,
      },
    });

    if (!sale) {
      throw new NotFoundError('Sale', saleId);
    }

    return sale;
  }
}
