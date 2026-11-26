import Decimal from 'decimal.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, ConflictError, ForbiddenError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { PosService } from '../pos/pos.service.js';
import { ExpensesService } from '../expenses/expenses.service.js';
import { InvoicingService } from '../invoicing/invoicing.service.js';
import { InventoryService } from '../inventory/inventory.service.js';
import { JournalService } from '../accounting/journal.service.js';
import {
  createAccountSchema,
  postManualJournalEntrySchema,
} from '../accounting/accounting.schemas.js';
import { PurchasesService } from '../purchases/purchases.service.js';
import { PushSyncInput, SyncMutation } from './sync.schemas.js';

const SYNC_ENTITY_PERMISSION_MAP: Record<SyncMutation['entityType'], string> = {
  SALE: 'sales.create',
  EXPENSE: 'expenses.create',
  INVOICE: 'invoicing.create',
  CUSTOMER: 'invoicing.create',
  STOCK_MOVEMENT: 'inventory.adjust',
  PRODUCT: 'inventory.create',
  CATEGORY: 'inventory.create',
  SUPPLIER: 'inventory.create',
  ACCOUNT: 'accounting.accounts.manage',
  JOURNAL_ENTRY: 'accounting.journal.post',
  PURCHASE_BILL: 'purchases.create',
};

export class SyncService {
  /**
   * High-throughput atomic sync push endpoint for offline desktop registers.
   * Validates per-entity RBAC permissions up front (STRIDE: Elevation of Privilege)
   * before processing batched mutations idempotently.
   */
  static async push(
    companyId: string,
    userId: string,
    input: PushSyncInput,
    callerPermissions?: string[]
  ) {
    if (callerPermissions !== undefined) {
      const granted = new Set(callerPermissions);
      for (const mutation of input.mutations) {
        const requiredPerm = SYNC_ENTITY_PERMISSION_MAP[mutation.entityType];
        if (!requiredPerm || !granted.has(requiredPerm)) {
          throw new ForbiddenError(
            `Sync denied: you lack permission '${requiredPerm ?? mutation.entityType}' required to push ${mutation.entityType} mutations.`
          );
        }
      }
    }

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

      case 'PRODUCT': {
        const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
        const payload = {
          ...(mutation.payload as any),
          ...(uuidRegex.test(mutation.entityId) ? { id: mutation.entityId } : {}),
        };
        const result = await InventoryService.createProduct(companyId, userId, payload);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:PRODUCT',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'CATEGORY': {
        const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
        const payload = {
          ...(mutation.payload as any),
          ...(uuidRegex.test(mutation.entityId) ? { id: mutation.entityId } : {}),
        };
        const result = await InventoryService.createCategory(companyId, payload);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:CATEGORY',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'SUPPLIER': {
        const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
        const payload = {
          ...(mutation.payload as any),
          ...(uuidRegex.test(mutation.entityId) ? { id: mutation.entityId } : {}),
        };
        const result = await InventoryService.createSupplier(companyId, payload);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:SUPPLIER',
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

      case 'ACCOUNT': {
        const validated = createAccountSchema.parse(mutation.payload);
        const openingBal = BHDDecimal.roundBHD(new Decimal(validated.openingBalance ?? 0));
        if (openingBal.gt(0) && validated.code === '3010') {
          throw new BadRequestError('Post a manual journal entry instead of setting an opening balance on 3010.');
        }
        const existing = await rawPrisma.account.findUnique({
          where: { companyId_code: { companyId, code: validated.code } },
        });
        if (existing) {
          throw new ConflictError(`An account with code '${validated.code}' already exists.`);
        }
        if (validated.parentId) {
          await assertTenantOwned(
            rawPrisma.account.findFirst({ where: { id: validated.parentId, companyId } }),
            'Parent Account',
            validated.parentId
          );
        }
        const result = await rawPrisma.$transaction(async (tx) => {
          const account = await tx.account.create({
            data: {
              companyId,
              code: validated.code,
              name: validated.name,
              category: validated.category,
              normalBalance: validated.normalBalance,
              parentId: validated.parentId,
            },
          });
          if (openingBal.gt(0)) {
            const isDebitNormal = validated.normalBalance === 'DEBIT';
            await JournalService.postEntry(
              {
                companyId,
                userId,
                description: `Opening balance for ${validated.code} ${validated.name}`,
                referenceType: 'OPENING_BALANCE',
                referenceId: account.id,
                lines: [
                  {
                    accountCode: validated.code,
                    debit: isDebitNormal ? openingBal : new Decimal(0),
                    credit: isDebitNormal ? new Decimal(0) : openingBal,
                    description: `Opening balance (${validated.name})`,
                  },
                  {
                    accountCode: '3010',
                    debit: isDebitNormal ? new Decimal(0) : openingBal,
                    credit: isDebitNormal ? openingBal : new Decimal(0),
                    description: `Owner Capital offset for ${validated.code}`,
                  },
                ],
              },
              tx
            );
          }
          return account;
        });
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:ACCOUNT',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'JOURNAL_ENTRY': {
        const validated = postManualJournalEntrySchema.parse(mutation.payload);
        const result = await JournalService.postEntry({
          companyId,
          userId,
          description: validated.description,
          transactionDate: validated.transactionDate ? new Date(validated.transactionDate) : undefined,
          referenceType: 'MANUAL_JOURNAL',
          lines: validated.lines.map((l) => ({
            accountCode: l.accountCode,
            debit: new Decimal(l.debit),
            credit: new Decimal(l.credit),
            description: l.description,
          })),
        });
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:JOURNAL_ENTRY',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'PURCHASE_BILL': {
        const result = await PurchasesService.createBill(
          companyId,
          userId,
          mutation.payload as any
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:PURCHASE_BILL',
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
   * Pulls state changes across products, categories, suppliers, customers,
   * accounts (with live ledger balances), journal entries, sales, and expenses.
   */
  static async pull(companyId: string, since?: string, limit = 250) {
    const sinceDate = since ? new Date(since) : new Date(0);

    const [
      products,
      categories,
      suppliers,
      customers,
      rawAccounts,
      accountTotals,
      journalEntries,
      sales,
      expenses,
    ] = await Promise.all([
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
      rawPrisma.supplier.findMany({
        where: {
          companyId,
          createdAt: { gte: sinceDate },
        },
        take: limit,
        orderBy: { createdAt: 'asc' },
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
        orderBy: [{ category: 'asc' }, { code: 'asc' }],
        take: limit,
      }),
      rawPrisma.journalLine.groupBy({
        by: ['accountId'],
        where: {
          journalEntry: { companyId, status: { in: ['POSTED', 'REVERSED'] } },
        },
        _sum: { debit: true, credit: true },
      }),
      rawPrisma.journalEntry.findMany({
        where: {
          companyId,
          createdAt: { gte: sinceDate },
        },
        include: {
          lines: {
            include: {
              account: { select: { id: true, code: true, name: true } },
            },
          },
          createdBy: { select: { fullName: true } },
        },
        take: limit,
        orderBy: { transactionDate: 'desc' },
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

    const balanceMap = new Map<string, { debit: Decimal; credit: Decimal }>();
    for (const row of accountTotals) {
      balanceMap.set(row.accountId, {
        debit: new Decimal((row._sum.debit ?? 0).toString()),
        credit: new Decimal((row._sum.credit ?? 0).toString()),
      });
    }

    const accounts = rawAccounts.map((acc) => {
      const sums = balanceMap.get(acc.id) ?? {
        debit: new Decimal(0),
        credit: new Decimal(0),
      };
      const net =
        acc.normalBalance === 'DEBIT'
          ? sums.debit.sub(sums.credit)
          : sums.credit.sub(sums.debit);
      return {
        ...acc,
        balance: BHDDecimal.roundBHD(net).toNumber(),
      };
    });

    return {
      products,
      categories,
      suppliers,
      customers,
      accounts,
      journalEntries,
      sales,
      expenses,
      serverTime: new Date().toISOString(),
    };
  }
}
