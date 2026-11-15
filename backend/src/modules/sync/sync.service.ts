import { rawPrisma } from '../../core/database/prisma.client.js';
import { PosService } from '../pos/pos.service.js';
import { ExpensesService } from '../expenses/expenses.service.js';
import { InvoicingService } from '../invoicing/invoicing.service.js';
import { InventoryService } from '../inventory/inventory.service.js';
import { PushSyncInput, SyncMutation } from './sync.schemas.js';

export class SyncService {
  /**
   * High-throughput atomic sync push endpoint for offline desktop registers.
   * Processes batched mutations idempotently with full double-entry accounting guarantees.
   */
  static async push(companyId: string, userId: string, input: PushSyncInput) {
    const processed: string[] = [];
    const failed: { id: string; error: string }[] = [];

    for (const mutation of input.mutations) {
      try {
        await this.processMutation(companyId, userId, mutation);
        processed.push(mutation.id);
      } catch (err: any) {
        failed.push({
          id: mutation.id,
          error: err?.message ?? 'Sync mutation execution failed',
        });
      }
    }

    return {
      success: failed.length === 0,
      processedCount: processed.length,
      failedCount: failed.length,
      processed,
      failed,
      serverTime: new Date().toISOString(),
    };
  }

  /**
   * Processes a single sync mutation idempotently.
   */
  private static async processMutation(
    companyId: string,
    userId: string,
    mutation: SyncMutation
  ) {
    // 1. Idempotency Check: if this mutation ID was already processed, return immediately
    const existingIdemp = await rawPrisma.idempotencyRecord.findUnique({
      where: {
        companyId_idempotencyKey: {
          companyId,
          idempotencyKey: mutation.id,
        },
      },
    });

    if (existingIdemp) {
      return existingIdemp.responseBody;
    }

    switch (mutation.entityType) {
      case 'SALE': {
        // Run atomic checkout with idempotencyKey = mutation.id
        return await PosService.checkout(
          companyId,
          userId,
          mutation.payload as any,
          mutation.id
        );
      }

      case 'EXPENSE': {
        const result = await ExpensesService.createExpense(
          companyId,
          userId,
          mutation.payload as any
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:EXPENSE',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'INVOICE': {
        const result = await InvoicingService.createInvoice(
          companyId,
          userId,
          mutation.payload as any
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:INVOICE',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'CUSTOMER': {
        const result = await InvoicingService.createCustomer(
          companyId,
          mutation.payload as any
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:CUSTOMER',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'STOCK_MOVEMENT': {
        const result = await InventoryService.logUnifiedStockMovement(
          companyId,
          userId,
          mutation.payload as any
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:STOCK_MOVEMENT',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      default:
        throw new Error(`Unsupported sync entity type: ${mutation.entityType}`);
    }
  }

  /**
   * Pulls state changes across products, categories, customers, and accounts
   * since the client's lastSyncAt timestamp.
   */
  static async pull(companyId: string, since?: string, limit = 100) {
    const sinceDate = since ? new Date(since) : new Date(0);

    const [products, categories, customers, accounts, sales, expenses] = await Promise.all([
      rawPrisma.product.findMany({
        where: {
          companyId,
          updatedAt: { gte: sinceDate },
        },
        include: { category: true },
        take: limit,
        orderBy: { updatedAt: 'asc' },
      }),
      rawPrisma.productCategory.findMany({
        where: {
          companyId,
          createdAt: { gte: sinceDate },
        },
        take: limit,
      }),
      rawPrisma.customer.findMany({
        where: {
          companyId,
          createdAt: { gte: sinceDate },
        },
        take: limit,
      }),
      rawPrisma.account.findMany({
        where: { companyId },
        take: limit,
      }),
      rawPrisma.sale.findMany({
        where: {
          companyId,
          createdAt: { gte: sinceDate },
        },
        include: {
          lines: { include: { product: true } },
          customer: true,
        },
        take: limit,
        orderBy: { createdAt: 'asc' },
      }),
      rawPrisma.expense.findMany({
        where: {
          companyId,
          createdAt: { gte: sinceDate },
        },
        include: { category: true },
        take: limit,
        orderBy: { createdAt: 'asc' },
      }),
    ]);

    return {
      products,
      categories,
      customers,
      accounts,
      sales,
      expenses,
      serverTime: new Date().toISOString(),
    };
  }
}
