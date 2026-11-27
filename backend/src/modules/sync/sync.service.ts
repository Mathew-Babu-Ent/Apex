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
  liquidityTransferSchema,
  postManualJournalEntrySchema,
} from '../accounting/accounting.schemas.js';
import { PurchasesService } from '../purchases/purchases.service.js';
import { CreditNotesService } from '../credit-notes/credit-notes.service.js';
import { VendorCreditsService } from '../vendor-credits/vendor-credits.service.js';
import { EstimatesService } from '../estimates/estimates.service.js';
import { PurchaseOrdersService } from '../purchase-orders/purchase-orders.service.js';
import { VouchersService } from '../vouchers/vouchers.service.js';
import { DeliveryNotesService } from '../delivery-notes/delivery-notes.service.js';
import { PushSyncInput, SyncMutation } from './sync.schemas.js';

export const SYNC_ENTITY_PERMISSION_MAP: Record<SyncMutation['entityType'], string> = {
  SALE: 'sales.create',
  EXPENSE: 'expenses.create',
  EXPENSE_CATEGORY: 'expenses.create',
  EXPENSE_UPDATE: 'expenses.edit',
  EXPENSE_DELETE: 'expenses.delete',
  INVOICE: 'invoicing.create',
  INVOICE_STATUS: 'invoicing.edit',
  INVOICE_CANCEL: 'invoicing.edit',
  CUSTOMER: 'invoicing.create',
  STOCK_MOVEMENT: 'inventory.adjust',
  PRODUCT: 'inventory.create',
  CATEGORY: 'inventory.create',
  SUPPLIER: 'inventory.create',
  ACCOUNT: 'accounting.accounts.manage',
  JOURNAL_ENTRY: 'accounting.journal.post',
  LIQUIDITY_TRANSFER: 'accounting.transfers',
  PURCHASE_BILL: 'purchases.create',
  PURCHASE_PAY: 'purchases.pay',
  CREDIT_NOTE: 'invoicing.create',
  VENDOR_CREDIT: 'purchases.create',
  ESTIMATE: 'invoicing.create',
  PURCHASE_ORDER: 'purchases.create',
  RECEIPT_VOUCHER: 'invoicing.edit',
  PAYMENT_VOUCHER: 'purchases.pay',
  DELIVERY_NOTE: 'invoicing.create',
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

      case 'EXPENSE_CATEGORY': {
        const result = await ExpensesService.createCategory(companyId, mutation.payload as any);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:EXPENSE_CATEGORY',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'EXPENSE_UPDATE': {
        const result = await ExpensesService.editExpense(
          companyId,
          userId,
          mutation.entityId,
          mutation.payload as any
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:EXPENSE_UPDATE',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'EXPENSE_DELETE': {
        const result = await ExpensesService.deleteExpense(companyId, userId, mutation.entityId);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:EXPENSE_DELETE',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'INVOICE_STATUS': {
        const result = await InvoicingService.updateInvoiceStatus(
          companyId,
          userId,
          mutation.entityId,
          mutation.payload as any
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:INVOICE_STATUS',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'INVOICE_CANCEL': {
        const result = await InvoicingService.cancelInvoice(
          companyId,
          userId,
          mutation.entityId,
          mutation.payload as any
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:INVOICE_CANCEL',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'PURCHASE_PAY': {
        const result = await PurchasesService.recordPayment(
          companyId,
          userId,
          mutation.entityId,
          mutation.payload as any
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:PURCHASE_PAY',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'LIQUIDITY_TRANSFER': {
        const validated = liquidityTransferSchema.parse(mutation.payload);
        const result = await JournalService.transferLiquidity({
          companyId,
          userId,
          fromAccountCode: validated.fromAccountCode,
          toAccountCode: validated.toAccountCode,
          amount: validated.amount,
          description: validated.description,
        });
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:LIQUIDITY_TRANSFER',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'CREDIT_NOTE': {
        const result = await CreditNotesService.createCreditNote(companyId, userId, mutation.payload as any);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:CREDIT_NOTE',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'VENDOR_CREDIT': {
        const result = await VendorCreditsService.createVendorCredit(companyId, userId, mutation.payload as any);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:VENDOR_CREDIT',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'ESTIMATE': {
        const result = await EstimatesService.createEstimate(companyId, userId, mutation.payload as any);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:ESTIMATE',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'PURCHASE_ORDER': {
        const result = await PurchaseOrdersService.createPurchaseOrder(companyId, userId, mutation.payload as any);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:PURCHASE_ORDER',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'RECEIPT_VOUCHER': {
        const result = await VouchersService.createReceiptVoucher(companyId, userId, mutation.payload as any);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:RECEIPT_VOUCHER',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'PAYMENT_VOUCHER': {
        const result = await VouchersService.createPaymentVoucher(companyId, userId, mutation.payload as any);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:PAYMENT_VOUCHER',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'DELIVERY_NOTE': {
        const result = await DeliveryNotesService.createDeliveryNote(companyId, userId, mutation.payload as any);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:DELIVERY_NOTE',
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
   * Pulls complete workspace state changes across inventory, accounting,
   * sales/purchases/expenses, team/roles/logs, and document modules.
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
      expenseCategories,
      recurringExpenses,
      members,
      roles,
      activityLogs,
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
      rawPrisma.expenseCategory.findMany({
        where: { companyId },
        take: limit,
        orderBy: { name: 'asc' },
      }),
      rawPrisma.recurringExpense.findMany({
        where: { companyId },
        include: { category: true },
        take: limit,
        orderBy: { nextExpenseDate: 'asc' },
      }),
      rawPrisma.companyMembership.findMany({
        where: { companyId },
        include: {
          user: { select: { id: true, fullName: true, email: true } },
          roles: { select: { roleId: true } },
        },
        take: limit,
      }),
      rawPrisma.role.findMany({
        where: { companyId },
        include: {
          permissions: { include: { permission: { select: { key: true } } } },
        },
        take: limit,
      }),
      rawPrisma.auditLog.findMany({
        where: {
          companyId,
          timestamp: { gte: sinceDate },
        },
        include: { user: { select: { fullName: true } } },
        take: limit,
        orderBy: { timestamp: 'desc' },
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
      expenseCategories,
      recurringExpenses,
      members,
      roles,
      activityLogs,
      serverTime: new Date().toISOString(),
    };
  }
}
