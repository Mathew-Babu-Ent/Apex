import Decimal from 'decimal.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, ConflictError, ForbiddenError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { PosService } from '../pos/pos.service.js';
import { ExpensesService } from '../expenses/expenses.service.js';
import {
  createRecurringExpenseSchema,
  updateRecurringExpenseSchema,
} from '../expenses/expenses.schemas.js';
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
import { ReconciliationService } from '../reconciliation/reconciliation.service.js';
import { OnboardingService } from '../onboarding/onboarding.service.js';
import {
  applyCreditNoteSchema,
  createCreditNoteSchema,
  refundCreditNoteSchema,
  voidCreditNoteSchema,
} from '../credit-notes/credit-notes.schemas.js';
import {
  applyVendorCreditSchema,
  createVendorCreditSchema,
  refundVendorCreditSchema,
  voidVendorCreditSchema,
} from '../vendor-credits/vendor-credits.schemas.js';
import {
  createEstimateSchema,
  updateEstimateSchema,
  updateEstimateStatusSchema,
} from '../estimates/estimates.schemas.js';
import {
  createPurchaseOrderSchema,
  updatePurchaseOrderStatusSchema,
} from '../purchase-orders/purchase-orders.schemas.js';
import {
  createPaymentVoucherSchema,
  createReceiptVoucherSchema,
  voidVoucherSchema,
} from '../vouchers/vouchers.schemas.js';
import {
  createDeliveryNoteSchema,
  updateDeliveryNoteStatusSchema,
} from '../delivery-notes/delivery-notes.schemas.js';
import {
  completeReconciliationSchema,
  createReconciliationSchema,
  importStatementSchema,
  matchLineSchema,
} from '../reconciliation/reconciliation.schemas.js';
import {
  categorizeBankLineSchema,
  createRuleSchema,
  importCategorizedExpensesSchema,
  importInventorySchema,
  importSubledgersSchema,
  openingTrialBalanceSchema,
} from '../onboarding/onboarding.schemas.js';
import { PushSyncInput, SyncMutation } from './sync.schemas.js';

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
function asUuidOrUndefined(val: string | undefined): string | undefined {
  return val && UUID_REGEX.test(val) ? val : undefined;
}

export const SYNC_ENTITY_PERMISSION_MAP: Record<SyncMutation['entityType'], string> = {
  SALE: 'sales.create',
  EXPENSE: 'expenses.create',
  EXPENSE_CATEGORY: 'expenses.create',
  EXPENSE_UPDATE: 'expenses.edit',
  EXPENSE_DELETE: 'expenses.delete',
  EXPENSE_SETTLEMENT: 'expenses.create',
  EXPENSE_PAYMENT_REVERT: 'expenses.create',
  RECURRING_EXPENSE: 'expenses.create',
  RECURRING_EXPENSE_UPDATE: 'expenses.edit',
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
  CREDIT_NOTE_APPLY: 'invoicing.edit',
  CREDIT_NOTE_REFUND: 'invoicing.edit',
  CREDIT_NOTE_VOID: 'invoicing.edit',
  VENDOR_CREDIT: 'purchases.create',
  VENDOR_CREDIT_APPLY: 'purchases.edit',
  VENDOR_CREDIT_REFUND: 'purchases.edit',
  VENDOR_CREDIT_VOID: 'purchases.edit',
  ESTIMATE: 'invoicing.create',
  ESTIMATE_STATUS: 'invoicing.edit',
  PURCHASE_ORDER: 'purchases.create',
  PURCHASE_ORDER_STATUS: 'purchases.edit',
  RECEIPT_VOUCHER: 'invoicing.edit',
  RECEIPT_VOUCHER_VOID: 'invoicing.edit',
  PAYMENT_VOUCHER: 'purchases.pay',
  PAYMENT_VOUCHER_VOID: 'purchases.pay',
  DELIVERY_NOTE: 'invoicing.create',
  DELIVERY_NOTE_STATUS: 'invoicing.edit',
  CATEGORIZATION_RULE: 'accounting.accounts.manage',
  ONBOARDING_TRIAL_BALANCE: 'accounting.journal.post',
  ONBOARDING_SUBLEDGERS: 'invoicing.create',
  ONBOARDING_INVENTORY: 'inventory.manage',
  ONBOARDING_EXPENSES: 'expenses.manage',
  ONBOARDING_BATCH_ROLLBACK: 'accounting.journal.post',
  BANK_RECONCILIATION: 'accounting.journal.post',
  BANK_RECONCILIATION_IMPORT: 'accounting.journal.post',
  BANK_RECONCILIATION_MATCH: 'accounting.journal.post',
  BANK_RECONCILIATION_POST_MATCH: 'accounting.journal.post',
  BANK_RECONCILIATION_COMPLETE: 'accounting.journal.post',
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
        if (mutation.entityType === 'JOURNAL_ENTRY' && mutation.payload?.linkOperational?.kind) {
          const linkKind = mutation.payload.linkOperational.kind;
          const extraPerm =
            linkKind === 'EXPENSE'
              ? 'expenses.create'
              : linkKind === 'PURCHASE_BILL'
                ? 'purchases.create'
                : linkKind === 'INVOICE'
                  ? 'invoicing.create'
                  : null;
          if (extraPerm && !granted.has('*') && !granted.has(extraPerm)) {
            throw new ForbiddenError(`Sync denied: missing required permission '${extraPerm}' for linked ${linkKind}.`);
          }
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
        const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
        const payload = {
          ...(mutation.payload as any),
          ...(uuidRegex.test(mutation.entityId) ? { id: mutation.entityId } : {}),
        };
        const result = await ExpensesService.createExpense(
          companyId,
          userId,
          payload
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
        const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
        const payload = {
          ...(mutation.payload as any),
          ...(uuidRegex.test(mutation.entityId) ? { id: mutation.entityId } : {}),
        };
        const result = await InvoicingService.createInvoice(
          companyId,
          userId,
          payload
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
        const result = validated.linkOperational
          ? await JournalService.postManualEntry({
              companyId,
              userId,
              description: validated.description,
              transactionDate: validated.transactionDate ? new Date(validated.transactionDate) : undefined,
              lines: validated.lines.map((l) => ({
                accountCode: l.accountCode,
                debit: new Decimal(l.debit),
                credit: new Decimal(l.credit),
                description: l.description,
                partyId: l.partyId ?? undefined,
                partyLedgerId: l.partyLedgerId ?? undefined,
              })),
              linkOperational: validated.linkOperational,
            })
          : await JournalService.postEntry({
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
                partyId: l.partyId ?? undefined,
                partyLedgerId: l.partyLedgerId ?? undefined,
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
        const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
        const payload = {
          ...(mutation.payload as any),
          ...(uuidRegex.test(mutation.entityId) ? { id: mutation.entityId } : {}),
        };
        const result = await ExpensesService.createCategory(companyId, payload);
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

      case 'EXPENSE_SETTLEMENT': {
        const result = await ExpensesService.recordExpensePayment(
          companyId,
          userId,
          mutation.entityId,
          mutation.payload as any
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:EXPENSE_SETTLEMENT',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'EXPENSE_PAYMENT_REVERT': {
        const payload = (mutation.payload as { reason?: string } | undefined) ?? {};
        const result = await ExpensesService.revertExpensePayment(
          companyId,
          userId,
          mutation.entityId,
          payload.reason
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:EXPENSE_PAYMENT_REVERT',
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
        const validated = createCreditNoteSchema.parse(mutation.payload);
        const result = await CreditNotesService.createCreditNote(
          companyId,
          userId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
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

      case 'CREDIT_NOTE_APPLY': {
        const validated = applyCreditNoteSchema.parse(mutation.payload);
        const result = await CreditNotesService.applyToInvoice(companyId, userId, mutation.entityId, validated);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:CREDIT_NOTE_APPLY',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'CREDIT_NOTE_REFUND': {
        const validated = refundCreditNoteSchema.parse(mutation.payload);
        const result = await CreditNotesService.refundCreditNote(companyId, userId, mutation.entityId, validated);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:CREDIT_NOTE_REFUND',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'CREDIT_NOTE_VOID': {
        const validated = voidCreditNoteSchema.parse(mutation.payload || {});
        const result = await CreditNotesService.voidCreditNote(companyId, userId, mutation.entityId, validated);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:CREDIT_NOTE_VOID',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'VENDOR_CREDIT': {
        const validated = createVendorCreditSchema.parse(mutation.payload);
        const result = await VendorCreditsService.createVendorCredit(
          companyId,
          userId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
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

      case 'VENDOR_CREDIT_APPLY': {
        const validated = applyVendorCreditSchema.parse(mutation.payload);
        const result = await VendorCreditsService.applyToBill(companyId, userId, mutation.entityId, validated);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:VENDOR_CREDIT_APPLY',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'VENDOR_CREDIT_REFUND': {
        const validated = refundVendorCreditSchema.parse(mutation.payload);
        const result = await VendorCreditsService.refundVendorCredit(companyId, userId, mutation.entityId, validated);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:VENDOR_CREDIT_REFUND',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'VENDOR_CREDIT_VOID': {
        const validated = voidVendorCreditSchema.parse(mutation.payload || {});
        const result = await VendorCreditsService.voidVendorCredit(companyId, userId, mutation.entityId, validated);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:VENDOR_CREDIT_VOID',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'ESTIMATE': {
        const result =
          mutation.action === 'UPDATE'
            ? await EstimatesService.updateEstimate(
                companyId,
                userId,
                mutation.entityId,
                updateEstimateSchema.parse(mutation.payload)
              )
            : await EstimatesService.createEstimate(
                companyId,
                userId,
                createEstimateSchema.parse(mutation.payload),
                asUuidOrUndefined(mutation.entityId)
              );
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

      case 'ESTIMATE_STATUS': {
        const validated = updateEstimateStatusSchema.parse(mutation.payload);
        const result = await EstimatesService.updateStatus(companyId, userId, mutation.entityId, validated);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:ESTIMATE_STATUS',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'PURCHASE_ORDER': {
        const validated = createPurchaseOrderSchema.parse(mutation.payload);
        const result = await PurchaseOrdersService.createPurchaseOrder(
          companyId,
          userId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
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

      case 'PURCHASE_ORDER_STATUS': {
        const validated = updatePurchaseOrderStatusSchema.parse(mutation.payload);
        const result = await PurchaseOrdersService.updateStatus(companyId, userId, mutation.entityId, validated);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:PURCHASE_ORDER_STATUS',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'RECEIPT_VOUCHER': {
        const validated = createReceiptVoucherSchema.parse(mutation.payload);
        const result = await VouchersService.createReceiptVoucher(
          companyId,
          userId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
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

      case 'RECEIPT_VOUCHER_VOID': {
        const validated = voidVoucherSchema.parse(mutation.payload || {});
        const result = await VouchersService.voidReceiptVoucher(
          companyId,
          userId,
          mutation.entityId,
          validated.reason
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:RECEIPT_VOUCHER_VOID',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'PAYMENT_VOUCHER': {
        const validated = createPaymentVoucherSchema.parse(mutation.payload);
        const result = await VouchersService.createPaymentVoucher(
          companyId,
          userId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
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

      case 'PAYMENT_VOUCHER_VOID': {
        const validated = voidVoucherSchema.parse(mutation.payload || {});
        const result = await VouchersService.voidPaymentVoucher(
          companyId,
          userId,
          mutation.entityId,
          validated.reason
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:PAYMENT_VOUCHER_VOID',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'DELIVERY_NOTE': {
        const validated = createDeliveryNoteSchema.parse(mutation.payload);
        const result = await DeliveryNotesService.createDeliveryNote(
          companyId,
          userId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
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

      case 'DELIVERY_NOTE_STATUS': {
        const validated = updateDeliveryNoteStatusSchema.parse(mutation.payload);
        const result = await DeliveryNotesService.updateStatus(companyId, userId, mutation.entityId, validated);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:DELIVERY_NOTE_STATUS',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'CATEGORIZATION_RULE': {
        const result =
          mutation.action === 'DELETE'
            ? await OnboardingService.deleteRule(companyId, userId, mutation.entityId)
            : await OnboardingService.saveRule(
                companyId,
                userId,
                createRuleSchema.parse(mutation.payload),
                asUuidOrUndefined(mutation.entityId)
              );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:CATEGORIZATION_RULE',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'ONBOARDING_TRIAL_BALANCE': {
        const validated = openingTrialBalanceSchema.parse(mutation.payload);
        const result = await OnboardingService.importOpeningTrialBalance(
          companyId,
          userId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:ONBOARDING_TRIAL_BALANCE',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'ONBOARDING_SUBLEDGERS': {
        const validated = importSubledgersSchema.parse(mutation.payload);
        const result = await OnboardingService.importSubledgers(
          companyId,
          userId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:ONBOARDING_SUBLEDGERS',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'ONBOARDING_INVENTORY': {
        const validated = importInventorySchema.parse(mutation.payload);
        const result = await OnboardingService.importInventory(
          companyId,
          userId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:ONBOARDING_INVENTORY',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'ONBOARDING_EXPENSES': {
        const validated = importCategorizedExpensesSchema.parse(mutation.payload);
        const result = await OnboardingService.importCategorizedExpenses(
          companyId,
          userId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:ONBOARDING_EXPENSES',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'ONBOARDING_BATCH_ROLLBACK': {
        const result = await OnboardingService.rollbackBatch(companyId, userId, mutation.entityId);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:ONBOARDING_BATCH_ROLLBACK',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'BANK_RECONCILIATION': {
        const result =
          mutation.action === 'DELETE'
            ? await ReconciliationService.deleteReconciliation(companyId, userId, mutation.entityId)
            : await ReconciliationService.createReconciliation(
                companyId,
                userId,
                createReconciliationSchema.parse(mutation.payload),
                asUuidOrUndefined(mutation.entityId)
              );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:BANK_RECONCILIATION',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'BANK_RECONCILIATION_IMPORT': {
        const validated = importStatementSchema.parse(mutation.payload);
        const result = await ReconciliationService.importStatementLines(
          companyId,
          userId,
          mutation.entityId,
          validated
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:BANK_RECONCILIATION_IMPORT',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'BANK_RECONCILIATION_MATCH': {
        const lineId = String((mutation.payload as Record<string, unknown>).lineId ?? '');
        const validated = matchLineSchema.parse({
          journalLineId: (mutation.payload as Record<string, unknown>).journalLineId ?? null,
        });
        const result = await ReconciliationService.matchLine(
          companyId,
          userId,
          mutation.entityId,
          lineId,
          validated.journalLineId
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:BANK_RECONCILIATION_MATCH',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'BANK_RECONCILIATION_POST_MATCH': {
        const validated = categorizeBankLineSchema.parse(mutation.payload);
        const result = await OnboardingService.postUnmatchedBankLine(companyId, userId, validated);
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:BANK_RECONCILIATION_POST_MATCH',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'BANK_RECONCILIATION_COMPLETE': {
        const validated = completeReconciliationSchema.parse(mutation.payload || {});
        const result = await ReconciliationService.completeReconciliation(
          companyId,
          userId,
          mutation.entityId,
          validated.notes
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:BANK_RECONCILIATION_COMPLETE',
            responseCode: 200,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'RECURRING_EXPENSE': {
        const validated = createRecurringExpenseSchema.parse(mutation.payload);
        const result = await ExpensesService.createRecurringExpense(
          companyId,
          validated,
          asUuidOrUndefined(mutation.entityId)
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:RECURRING_EXPENSE',
            responseCode: 201,
            responseBody: result as any,
          },
        });
        return result;
      }

      case 'RECURRING_EXPENSE_UPDATE': {
        const validated = updateRecurringExpenseSchema.parse(mutation.payload);
        const result = await ExpensesService.updateRecurringExpense(
          companyId,
          mutation.entityId,
          validated
        );
        await rawPrisma.idempotencyRecord.create({
          data: {
            companyId,
            idempotencyKey: mutation.id,
            requestPath: '/sync/push:RECURRING_EXPENSE_UPDATE',
            responseCode: 200,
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
      rawMovements,
      rawInvoices,
      creditNotes,
      estimates,
      deliveryNotes,
      receiptVouchers,
      paymentVouchers,
      purchaseBills,
      purchaseOrders,
      vendorCredits,
      rawReconciliations,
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
        include: {
          category: { include: { defaultAccount: true } },
          supplier: { select: { id: true, name: true } },
        },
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
      rawPrisma.stockMovement.findMany({
        where: {
          companyId,
          timestamp: { gte: sinceDate },
        },
        select: {
          id: true,
          companyId: true,
          productId: true,
          movementType: true,
          quantity: true,
          costPerUnit: true,
          totalCost: true,
          paymentMethod: true,
          cashAmount: true,
          bankAmount: true,
          creditAmount: true,
          referenceId: true,
          supplierId: true,
          journalEntryId: true,
          receiptFileName: true,
          note: true,
          createdById: true,
          timestamp: true,
          product: { select: { id: true, name: true, sku: true, unit: true, remindAt: true } },
          supplier: {
            select: {
              id: true,
              name: true,
              contactPerson: true,
              email: true,
              phone: true,
              vatNumber: true,
              address: true,
            },
          },
          journalEntry: { select: { id: true, entryNumber: true, status: true } },
          createdBy: { select: { id: true, fullName: true, email: true } },
        },
        take: limit,
        orderBy: { timestamp: 'desc' },
      }),
      rawPrisma.invoice.findMany({
        where: {
          companyId,
          createdAt: { gte: sinceDate },
        },
        include: {
          customer: { select: { id: true, name: true, vatNumber: true, category: true } },
          lines: true,
          _count: { select: { lines: true } },
        },
        take: limit,
        orderBy: { createdAt: 'desc' },
      }),
      rawPrisma.creditNote.findMany({
        where: {
          companyId,
          updatedAt: { gte: sinceDate },
        },
        include: {
          customer: { select: { id: true, name: true, vatNumber: true, crNumber: true } },
          invoice: { select: { id: true, invoiceNumber: true, total: true } },
          items: true,
          createdBy: { select: { id: true, fullName: true } },
        },
        take: limit,
        orderBy: { createdAt: 'desc' },
      }),
      rawPrisma.estimate.findMany({
        where: {
          companyId,
          updatedAt: { gte: sinceDate },
        },
        include: { customer: true, items: true },
        take: limit,
        orderBy: { createdAt: 'desc' },
      }),
      rawPrisma.deliveryNote.findMany({
        where: {
          companyId,
          updatedAt: { gte: sinceDate },
        },
        include: {
          customer: { select: { id: true, name: true, phone: true, address: true } },
          invoice: { select: { id: true, invoiceNumber: true, orderNumber: true, issueDate: true } },
          items: {
            select: {
              id: true,
              productId: true,
              description: true,
              specifications: true,
              orderedQty: true,
              dispatchedQty: true,
            },
          },
        },
        take: limit,
        orderBy: { createdAt: 'desc' },
      }),
      rawPrisma.receiptVoucher.findMany({
        where: {
          companyId,
          updatedAt: { gte: sinceDate },
        },
        include: {
          customer: true,
          invoice: { select: { id: true, invoiceNumber: true, total: true, status: true } },
          journalEntry: { select: { id: true, entryNumber: true } },
        },
        take: limit,
        orderBy: { createdAt: 'desc' },
      }),
      rawPrisma.paymentVoucher.findMany({
        where: {
          companyId,
          updatedAt: { gte: sinceDate },
        },
        include: {
          supplier: true,
          bill: { select: { id: true, billNumber: true, totalAmount: true, status: true } },
          expenseAccount: { select: { id: true, code: true, name: true } },
          journalEntry: { select: { id: true, entryNumber: true } },
        },
        take: limit,
        orderBy: { createdAt: 'desc' },
      }),
      rawPrisma.purchaseBill.findMany({
        where: {
          companyId,
          updatedAt: { gte: sinceDate },
        },
        include: {
          supplier: true,
          items: true,
          createdBy: { select: { id: true, fullName: true, email: true } },
        },
        take: limit,
        orderBy: { billDate: 'desc' },
      }),
      rawPrisma.purchaseOrder.findMany({
        where: {
          companyId,
          updatedAt: { gte: sinceDate },
        },
        include: {
          supplier: true,
          expenseAccount: { select: { id: true, code: true, name: true } },
          items: true,
        },
        take: limit,
        orderBy: { createdAt: 'desc' },
      }),
      rawPrisma.vendorCredit.findMany({
        where: {
          companyId,
          updatedAt: { gte: sinceDate },
        },
        include: {
          supplier: { select: { id: true, name: true, contactPerson: true, vatNumber: true } },
          bill: { select: { id: true, billNumber: true, totalAmount: true } },
          items: true,
          createdBy: { select: { id: true, fullName: true } },
        },
        take: limit,
        orderBy: { createdAt: 'desc' },
      }),
      rawPrisma.bankReconciliation.findMany({
        where: {
          companyId,
          updatedAt: { gte: sinceDate },
        },
        include: {
          bankAccount: { select: { id: true, code: true, name: true, category: true } },
          lines: { select: { id: true, isMatched: true } },
        },
        take: limit,
        orderBy: [{ statementDate: 'desc' }, { createdAt: 'desc' }],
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

    const stockMovements = rawMovements.map((m) => InventoryService.formatMovement(m));
    const invoices = rawInvoices.map((inv) => ({
      ...inv,
      invoiceType: 'SALES',
      categoryLabel: inv.saleId ? 'Sales / POS' : 'Sales / Tax Invoice',
      partyName: inv.customer?.name ?? 'Walk-in Customer',
      isReadOnlyEntry: Boolean(inv.saleId),
    }));
    const bankReconciliations = rawReconciliations.map((rec) => {
      const totalLines = rec.lines.length;
      const matchedLines = rec.lines.filter((l) => l.isMatched).length;
      return {
        ...rec,
        totalLines,
        matchedLines,
        unmatchedLines: totalLines - matchedLines,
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
      stockMovements,
      invoices,
      creditNotes,
      estimates,
      deliveryNotes,
      receiptVouchers,
      paymentVouchers,
      purchaseBills,
      purchaseOrders,
      vendorCredits,
      bankReconciliations,
      serverTime: new Date().toISOString(),
    };
  }
}
