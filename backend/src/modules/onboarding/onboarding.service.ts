import { randomUUID } from 'node:crypto';
import Decimal from 'decimal.js';
import { AccountCategory, NormalBalance, Prisma, StockMovementType } from '@prisma/client';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, ConflictError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { assertTenantOwned } from '../../core/security/security.middleware.js';
import { JournalService } from '../accounting/journal.service.js';
import { ReconciliationService } from '../reconciliation/reconciliation.service.js';
import { PartiesService } from '../parties/parties.service.js';
import {
  CategorizeBankLineInput,
  CreateRuleInput,
  ImportCategorizedExpensesInput,
  ImportInventoryInput,
  ImportSubledgersInput,
  OpeningTrialBalanceInput,
} from './onboarding.schemas.js';

interface ImportBatchState {
  batchId: string;
  batchType: 'TRIAL_BALANCE' | 'SUBLEDGERS' | 'INVENTORY' | 'EXPENSES';
  cutOffDate: string;
  summary: string;
  counts: Record<string, number>;
  totalsBHD: Record<string, number>;
  createdIds: {
    journalEntryIds?: string[];
    customerIds?: string[];
    supplierIds?: string[];
    invoiceIds?: string[];
    purchaseBillIds?: string[];
    productIds?: string[];
    expenseIds?: string[];
    ruleIds?: string[];
  };
  rolledBack: boolean;
  rolledBackAt?: string;
  createdAt: string;
}

interface RulePayload {
  id: string;
  keyword: string;
  categoryName: string;
  accountCode: string;
  defaultHasVat: boolean;
  paymentMethod: string;
  createdAt: string;
}

/**
 * Month-1 Onboarding, Opening Balances, Messy Category Normalization & Bank-Feed Categorization Service.
 *
 * All writes execute inside tenant-scoped atomic Prisma transactions (`BHDDecimal` precision)
 * and record reversible `ImportBatch` metadata in `AuditLog` without requiring destructive migrations.
 */
export class OnboardingService {
  private static async ensureOpeningEquityAccount(
    companyId: string,
    tx: Prisma.TransactionClient | typeof rawPrisma
  ) {
    let acc = await tx.account.findUnique({
      where: { companyId_code: { companyId, code: '3090' } },
    });
    if (!acc) {
      acc = await tx.account.create({
        data: {
          companyId,
          code: '3090',
          name: 'Opening Balance Equity',
          category: AccountCategory.EQUITY,
          normalBalance: NormalBalance.CREDIT,
          isSystem: false,
        },
      });
    }
    return acc;
  }

  private static async ensureVatInputAccountExists(
    companyId: string,
    tx: Prisma.TransactionClient | typeof rawPrisma
  ) {
    const existing = await tx.account.findUnique({
      where: { companyId_code: { companyId, code: '2110' } },
    });
    if (!existing) {
      return tx.account.create({
        data: {
          companyId,
          code: '2110',
          name: 'VAT Payable / Input Tax',
          category: AccountCategory.LIABILITY,
          normalBalance: NormalBalance.CREDIT,
          isSystem: false,
        },
      });
    }
    return existing;
  }

  private static async ensureExpenseCategory(
    companyId: string,
    categoryName: string,
    accountCode: string | undefined,
    tx: Prisma.TransactionClient | typeof rawPrisma
  ) {
    const trimmedName = categoryName.trim() || 'Other';
    let existing = await tx.expenseCategory.findFirst({
      where: {
        companyId,
        name: { equals: trimmedName, mode: 'insensitive' },
      },
      include: { defaultAccount: true },
    });
    if (existing) {
      return existing;
    }

    let account = accountCode
      ? await tx.account.findUnique({
          where: { companyId_code: { companyId, code: accountCode } },
        })
      : null;

    if (!account) {
      account = await tx.account.findUnique({
        where: { companyId_code: { companyId, code: '6090' } },
      });
      if (!account) {
        account = await tx.account.create({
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
    }

    return tx.expenseCategory.create({
      data: {
        companyId,
        name: trimmedName,
        defaultAccountId: account.id,
      },
      include: { defaultAccount: true },
    });
  }

  private static async upsertRuleInTx(
    tx: Prisma.TransactionClient | typeof rawPrisma,
    companyId: string,
    userId: string,
    input: {
      keyword: string;
      categoryName: string;
      accountCode: string;
      defaultHasVat?: boolean;
      paymentMethod?: string;
    },
    overrideId?: string
  ): Promise<RulePayload> {
    const normalizedKeyword = input.keyword.trim().toLowerCase();
    const existingLogs = await tx.auditLog.findMany({
      where: {
        companyId,
        entityType: 'CategorizationRule',
        action: 'ONBOARDING_RULE',
      },
      orderBy: { timestamp: 'desc' },
      take: 200,
    });

    const match = existingLogs.find((log) => {
      const state = log.newState as Partial<RulePayload> | null;
      return state?.keyword?.toLowerCase() === normalizedKeyword;
    });

    const payload: RulePayload = {
      id: overrideId ?? match?.entityId ?? randomUUID(),
      keyword: input.keyword.trim(),
      categoryName: input.categoryName.trim(),
      accountCode: input.accountCode.trim(),
      defaultHasVat: Boolean(input.defaultHasVat),
      paymentMethod: input.paymentMethod ?? 'BANK_TRANSFER',
      createdAt: new Date().toISOString(),
    };

    if (match) {
      await tx.auditLog.update({
        where: { id: match.id },
        data: {
          userId,
          previousState: (match.newState ?? Prisma.JsonNull) as Prisma.InputJsonValue,
          newState: payload as unknown as Prisma.InputJsonValue,
        },
      });
    } else {
      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'ONBOARDING_RULE',
          entityType: 'CategorizationRule',
          entityId: payload.id,
          newState: payload as unknown as Prisma.InputJsonValue,
        },
      });
    }

    return payload;
  }

  private static async recordBatchInTx(
    tx: Prisma.TransactionClient | typeof rawPrisma,
    companyId: string,
    userId: string,
    batch: ImportBatchState
  ) {
    await tx.auditLog.create({
      data: {
        companyId,
        userId,
        action: 'ONBOARDING_BATCH',
        entityType: 'ImportBatch',
        entityId: batch.batchId,
        newState: batch as unknown as Prisma.InputJsonValue,
      },
    });
  }

  /**
   * 1. Post Opening Trial Balance as of the tenant's Month-1 cut-off date.
   * Optionally plugs imbalance to 3090 Opening Balance Equity, otherwise rejects unbalanced TB.
   */
  static async importOpeningTrialBalance(
    companyId: string,
    userId: string,
    input: OpeningTrialBalanceInput,
    overrideBatchId?: string
  ) {
    const cutOff = new Date(input.cutOffDate);
    const batchId = overrideBatchId || randomUUID();

    return rawPrisma.$transaction(async (tx) => {
      let totalDebit = new Decimal(0);
      let totalCredit = new Decimal(0);
      const journalLines: Array<{
        accountCode: string;
        debit: Decimal;
        credit: Decimal;
        description?: string;
      }> = [];

      for (const row of input.lines) {
        const debit = BHDDecimal.roundBHD(row.debit);
        const credit = BHDDecimal.roundBHD(row.credit);
        if (debit.gt(0) && credit.gt(0)) {
          throw new BadRequestError(
            `Account '${row.accountCode}' cannot have both non-zero debit and credit on the same Trial Balance row.`
          );
        }
        if (debit.eq(0) && credit.eq(0)) {
          continue;
        }
        totalDebit = totalDebit.add(debit);
        totalCredit = totalCredit.add(credit);
        journalLines.push({
          accountCode: row.accountCode,
          debit,
          credit,
          description: row.memo || `Opening balance (${input.cutOffDate})`,
        });
      }

      if (journalLines.length === 0) {
        throw new BadRequestError('Opening Trial Balance contains no non-zero rows.');
      }

      const diff = BHDDecimal.roundBHD(totalDebit.minus(totalCredit));
      if (!diff.eq(0)) {
        if (!input.plugToOpeningBalanceEquity) {
          BHDDecimal.assertBalanced(totalDebit, totalCredit, 'Opening Trial Balance');
        }
        await this.ensureOpeningEquityAccount(companyId, tx);
        if (diff.gt(0)) {
          // Total Debits > Credits => Credit 3090
          journalLines.push({
            accountCode: '3090',
            debit: new Decimal(0),
            credit: diff,
            description: `Opening Balance Equity plug (${input.cutOffDate})`,
          });
          totalCredit = totalCredit.add(diff);
        } else {
          const absDiff = diff.abs();
          journalLines.push({
            accountCode: '3090',
            debit: absDiff,
            credit: new Decimal(0),
            description: `Opening Balance Equity plug (${input.cutOffDate})`,
          });
          totalDebit = totalDebit.add(absDiff);
        }
      }

      const entry = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: input.description || `Opening Trial Balance as of ${input.cutOffDate}`,
          referenceType: 'OPENING_BALANCE',
          referenceId: batchId,
          transactionDate: cutOff,
          lines: journalLines,
        },
        tx
      );

      const batch: ImportBatchState = {
        batchId,
        batchType: 'TRIAL_BALANCE',
        cutOffDate: input.cutOffDate,
        summary: `Opening Trial Balance (${journalLines.length} lines, ${totalDebit.toFixed(3)} BHD)`,
        counts: { lines: journalLines.length, journalEntries: 1 },
        totalsBHD: { totalDebit: totalDebit.toNumber(), totalCredit: totalCredit.toNumber() },
        createdIds: { journalEntryIds: [entry.id] },
        rolledBack: false,
        createdAt: new Date().toISOString(),
      };
      await this.recordBatchInTx(tx, companyId, userId, batch);

      return { batch, journalEntry: entry };
    });
  }

  /**
   * 2. Import Customer Open AR & Supplier Open AP balances as of Month-1 cut-off date.
   */
  static async importSubledgers(
    companyId: string,
    userId: string,
    input: ImportSubledgersInput,
    overrideBatchId?: string
  ) {
    const cutOff = new Date(input.cutOffDate);
    const batchId = overrideBatchId || randomUUID();

    return rawPrisma.$transaction(async (tx) => {
      const createdCustomerIds: string[] = [];
      const createdSupplierIds: string[] = [];
      const createdInvoiceIds: string[] = [];
      const createdPurchaseBillIds: string[] = [];
      const createdJournalEntryIds: string[] = [];

      let totalAr = new Decimal(0);
      let totalAp = new Decimal(0);
      const shortBatchTag = batchId.slice(0, 6).toUpperCase();

      const arOpeningLines: Array<{ partyId: string; partyLedgerId: string; name: string; amount: Decimal }> = [];
      const apOpeningLines: Array<{ partyId: string; partyLedgerId: string; name: string; amount: Decimal }> = [];

      for (let i = 0; i < input.rows.length; i++) {
        const row = input.rows[i];
        const balance = BHDDecimal.roundBHD(row.openingBalance);
        if (balance.lte(0)) continue;

        if (row.kind === 'CUSTOMER') {
          let customer = await tx.customer.findFirst({
            where: {
              companyId,
              name: { equals: row.name, mode: 'insensitive' },
            },
          });
          if (!customer) {
            customer = await tx.customer.create({
              data: {
                companyId,
                name: row.name,
                category: 'CUSTOMER',
                email: row.email || null,
                phone: row.phone || null,
                vatNumber: row.vatNumber || null,
                notes: `Imported Month-1 opening customer (${input.cutOffDate})`,
              },
            });
            createdCustomerIds.push(customer.id);
          }

          const partyCtx = await PartiesService.ensurePartyForCustomerIdInTx(tx, companyId, customer.id);

          const invNumber = row.referenceNumber || `OPN-INV-${shortBatchTag}-${i + 1}`;
          const invoice = await tx.invoice.create({
            data: {
              companyId,
              customerId: customer.id,
              invoiceNumber: invNumber,
              invoiceType: 'SALES',
              issueDate: cutOff,
              dueDate: row.dueDate ? new Date(row.dueDate) : cutOff,
              subtotal: balance.toNumber(),
              taxTotal: 0,
              total: balance.toNumber(),
              status: 'ISSUED',
              notes: `Month-1 opening AR balance as of ${input.cutOffDate}`,
              lines: {
                create: [
                  {
                    description: `Opening AR Balance (${input.cutOffDate})`,
                    quantity: 1,
                    unitPrice: balance.toNumber(),
                    taxRate: 0,
                    taxAmount: 0,
                    lineTotal: balance.toNumber(),
                  },
                ],
              },
            },
          });
          createdInvoiceIds.push(invoice.id);
          totalAr = totalAr.add(balance);
          arOpeningLines.push({ partyId: partyCtx.partyId, partyLedgerId: partyCtx.partyLedgerId, name: customer.name, amount: balance });
        } else {
          let supplier = await tx.supplier.findFirst({
            where: {
              companyId,
              name: { equals: row.name, mode: 'insensitive' },
            },
          });
          if (!supplier) {
            supplier = await tx.supplier.create({
              data: {
                companyId,
                name: row.name,
                email: row.email || null,
                phone: row.phone || null,
                vatNumber: row.vatNumber || null,
              },
            });
            createdSupplierIds.push(supplier.id);
          }

          const partyCtx = await PartiesService.ensurePartyForSupplierIdInTx(tx, companyId, supplier.id);

          const billNumber = row.referenceNumber || `OPN-BILL-${shortBatchTag}-${i + 1}`;
          const bill = await tx.purchaseBill.create({
            data: {
              companyId,
              supplierId: supplier.id,
              billNumber,
              billDate: cutOff,
              dueDate: row.dueDate ? new Date(row.dueDate) : cutOff,
              subtotal: balance.toNumber(),
              taxAmount: 0,
              totalAmount: balance.toNumber(),
              status: 'PENDING',
              paymentSource: 'CREDIT',
              createdById: userId,
              notes: `Month-1 opening AP balance as of ${input.cutOffDate}`,
              items: {
                create: [
                  {
                    description: `Opening AP Balance (${input.cutOffDate})`,
                    quantity: 1,
                    unitCost: balance.toNumber(),
                    taxRate: 0,
                    taxAmount: 0,
                    lineTotal: balance.toNumber(),
                  },
                ],
              },
            },
          });
          createdPurchaseBillIds.push(bill.id);
          totalAp = totalAp.add(balance);
          apOpeningLines.push({ partyId: partyCtx.partyId, partyLedgerId: partyCtx.partyLedgerId, name: supplier.name, amount: balance });
        }
      }

      if (input.postAccountingEntry && (totalAr.gt(0) || totalAp.gt(0))) {
        await this.ensureOpeningEquityAccount(companyId, tx);
        const lines: Array<{ accountCode: string; debit: Decimal; credit: Decimal; description?: string; partyId?: string; partyLedgerId?: string }> = [];
        for (const item of arOpeningLines) {
          lines.push({
            accountCode: '1200',
            debit: item.amount,
            credit: new Decimal(0),
            description: `Opening AR - ${item.name} (${input.cutOffDate})`,
            partyId: item.partyId,
            partyLedgerId: item.partyLedgerId,
          });
        }
        for (const item of apOpeningLines) {
          lines.push({
            accountCode: '2010',
            debit: new Decimal(0),
            credit: item.amount,
            description: `Opening AP - ${item.name} (${input.cutOffDate})`,
            partyId: item.partyId,
            partyLedgerId: item.partyLedgerId,
          });
        }
        const equityDiff = BHDDecimal.roundBHD(totalAr.minus(totalAp));
        if (!equityDiff.eq(0)) {
          lines.push({
            accountCode: '3090',
            debit: equityDiff.lt(0) ? equityDiff.abs() : new Decimal(0),
            credit: equityDiff.gt(0) ? equityDiff : new Decimal(0),
            description: `Opening Balance Equity offset for subledgers (${input.cutOffDate})`,
          });
        }
        const entry = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `Month-1 Opening AR/AP Subledgers (${input.cutOffDate})`,
            referenceType: 'OPENING_BALANCE',
            referenceId: batchId,
            transactionDate: cutOff,
            lines,
          },
          tx
        );
        createdJournalEntryIds.push(entry.id);
      }

      const batch: ImportBatchState = {
        batchId,
        batchType: 'SUBLEDGERS',
        cutOffDate: input.cutOffDate,
        summary: `Opening AR (${totalAr.toFixed(3)} BHD) & AP (${totalAp.toFixed(3)} BHD)`,
        counts: {
          customersCreated: createdCustomerIds.length,
          suppliersCreated: createdSupplierIds.length,
          invoicesCreated: createdInvoiceIds.length,
          purchaseBillsCreated: createdPurchaseBillIds.length,
        },
        totalsBHD: {
          totalAr: totalAr.toNumber(),
          totalAp: totalAp.toNumber(),
        },
        createdIds: {
          customerIds: createdCustomerIds,
          supplierIds: createdSupplierIds,
          invoiceIds: createdInvoiceIds,
          purchaseBillIds: createdPurchaseBillIds,
          journalEntryIds: createdJournalEntryIds,
        },
        rolledBack: false,
        createdAt: new Date().toISOString(),
      };
      await this.recordBatchInTx(tx, companyId, userId, batch);

      return { batch };
    });
  }

  /**
   * 3. Import Opening Inventory catalog + Stock on Hand valuation.
   */
  static async importInventory(
    companyId: string,
    userId: string,
    input: ImportInventoryInput,
    overrideBatchId?: string
  ) {
    const cutOff = new Date(input.cutOffDate);
    const batchId = overrideBatchId || randomUUID();

    return rawPrisma.$transaction(async (tx) => {
      const createdProductIds: string[] = [];
      const createdJournalEntryIds: string[] = [];
      let totalInventoryValue = new Decimal(0);

      for (const row of input.rows) {
        let categoryId: string | null = null;
        if (row.categoryName && row.categoryName.trim().length > 0) {
          const catName = row.categoryName.trim();
          let cat = await tx.productCategory.findFirst({
            where: { companyId, name: { equals: catName, mode: 'insensitive' } },
          });
          if (!cat) {
            cat = await tx.productCategory.create({
              data: { companyId, name: catName },
            });
          }
          categoryId = cat.id;
        }

        const qty = BHDDecimal.roundBHD(row.quantity);
        const unitCost = BHDDecimal.roundBHD(row.purchaseCost);
        const sellPrice = BHDDecimal.roundBHD(row.sellingPrice);
        const rowVal = BHDDecimal.roundBHD(qty.mul(unitCost));

        const existing = await tx.product.findUnique({
          where: { companyId_sku: { companyId, sku: row.sku } },
        });

        let productId: string;
        if (existing) {
          const updated = await tx.product.update({
            where: { id: existing.id },
            data: {
              name: row.name,
              barcode: row.barcode || existing.barcode,
              categoryId: categoryId ?? existing.categoryId,
              unit: row.unit,
              purchaseCost: unitCost.toNumber(),
              sellingPrice: sellPrice.gt(0) ? sellPrice.toNumber() : existing.sellingPrice,
              stockQuantity: qty.toNumber(),
              reorderThreshold: BHDDecimal.roundBHD(row.reorderThreshold).toNumber(),
              taxRate: row.taxRate,
              isActive: true,
            },
          });
          productId = updated.id;
        } else {
          const created = await tx.product.create({
            data: {
              companyId,
              categoryId,
              sku: row.sku,
              name: row.name,
              barcode: row.barcode || null,
              unit: row.unit,
              purchaseCost: unitCost.toNumber(),
              sellingPrice: sellPrice.toNumber(),
              stockQuantity: qty.toNumber(),
              reorderThreshold: BHDDecimal.roundBHD(row.reorderThreshold).toNumber(),
              taxRate: row.taxRate,
              isActive: true,
            },
          });
          productId = created.id;
          createdProductIds.push(productId);
        }

        if (qty.gt(0)) {
          await tx.stockMovement.create({
            data: {
              companyId,
              productId,
              movementType: StockMovementType.MANUAL_ADJUSTMENT,
              quantity: qty.toNumber(),
              costPerUnit: unitCost.toNumber(),
              totalCost: rowVal.toNumber(),
              referenceId: batchId,
              note: `Month-1 opening inventory (${input.cutOffDate})`,
              createdById: userId,
              timestamp: cutOff,
            },
          });
          totalInventoryValue = totalInventoryValue.add(rowVal);
        }
      }

      if (input.postAccountingEntry && totalInventoryValue.gt(0)) {
        await this.ensureOpeningEquityAccount(companyId, tx);
        const entry = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `Month-1 Opening Inventory (${totalInventoryValue.toFixed(3)} BHD)`,
            referenceType: 'OPENING_BALANCE',
            referenceId: batchId,
            transactionDate: cutOff,
            lines: [
              {
                accountCode: '1300',
                debit: totalInventoryValue,
                credit: new Decimal(0),
                description: `Opening Inventory valuation (${input.cutOffDate})`,
              },
              {
                accountCode: '3090',
                debit: new Decimal(0),
                credit: totalInventoryValue,
                description: `Opening Balance Equity offset for inventory (${input.cutOffDate})`,
              },
            ],
          },
          tx
        );
        createdJournalEntryIds.push(entry.id);
      }

      const batch: ImportBatchState = {
        batchId,
        batchType: 'INVENTORY',
        cutOffDate: input.cutOffDate,
        summary: `Opening Inventory (${input.rows.length} SKUs, ${totalInventoryValue.toFixed(3)} BHD)`,
        counts: { rowsImported: input.rows.length, productsCreated: createdProductIds.length },
        totalsBHD: { totalInventoryValue: totalInventoryValue.toNumber() },
        createdIds: {
          productIds: createdProductIds,
          journalEntryIds: createdJournalEntryIds,
        },
        rolledBack: false,
        createdAt: new Date().toISOString(),
      };
      await this.recordBatchInTx(tx, companyId, userId, batch);

      return { batch };
    });
  }

  /**
   * 4. Normalize & import messy spreadsheet expenses + persist Merchant Keyword Auto-Rules.
   */
  static async importCategorizedExpenses(
    companyId: string,
    userId: string,
    input: ImportCategorizedExpensesInput,
    overrideBatchId?: string
  ) {
    const batchId = overrideBatchId || randomUUID();
    const cutOffDate = input.cutOffDate || new Date().toISOString().slice(0, 10);

    return rawPrisma.$transaction(async (tx) => {
      const createdExpenseIds: string[] = [];
      const createdJournalEntryIds: string[] = [];
      const createdRuleIds: string[] = [];
      let totalBHD = new Decimal(0);

      for (const row of input.rows) {
        const amountDec = BHDDecimal.roundBHD(row.amount);
        const taxDec = BHDDecimal.roundBHD(row.taxAmount);
        const totalDec = BHDDecimal.roundBHD(amountDec.add(taxDec));
        const expDate = new Date(row.expenseDate);

        const category = await this.ensureExpenseCategory(
          companyId,
          row.targetCategoryName,
          row.accountCode,
          tx
        );
        const debitCode = row.accountCode || category.defaultAccount?.code || '6090';
        const creditCode = row.paymentMethod === 'CASH' ? '1010' : '1020';

        const lines: Array<{ accountCode: string; debit: Decimal; credit: Decimal; description?: string }> = [
          {
            accountCode: debitCode,
            debit: amountDec,
            credit: new Decimal(0),
            description: `Expense (${category.name}): ${row.description}`,
          },
        ];

        if (taxDec.gt(0)) {
          await this.ensureVatInputAccountExists(companyId, tx);
          lines.push({
            accountCode: '2110',
            debit: taxDec,
            credit: new Decimal(0),
            description: `VAT Input Tax on ${row.description}`,
          });
        }

        lines.push({
          accountCode: creditCode,
          debit: new Decimal(0),
          credit: totalDec,
          description: `Disbursement (${row.paymentMethod})`,
        });

        const entry = await JournalService.postEntry(
          {
            companyId,
            userId,
            description: `Imported Expense: ${category.name} - ${row.description}`,
            referenceType: 'EXPENSE',
            referenceId: batchId,
            transactionDate: expDate,
            lines,
          },
          tx
        );
        createdJournalEntryIds.push(entry.id);

        const exp = await tx.expense.create({
          data: {
            companyId,
            categoryId: category.id,
            journalEntryId: entry.id,
            amount: amountDec.toNumber(),
            taxAmount: taxDec.toNumber(),
            total: totalDec.toNumber(),
            paymentMethod: row.paymentMethod,
            expenseDate: expDate,
            description: row.description,
          },
        });
        createdExpenseIds.push(exp.id);
        totalBHD = totalBHD.add(totalDec);

        if (row.saveRuleKeyword) {
          const rule = await this.upsertRuleInTx(tx, companyId, userId, {
            keyword: row.saveRuleKeyword,
            categoryName: category.name,
            accountCode: debitCode,
            defaultHasVat: taxDec.gt(0),
            paymentMethod: row.paymentMethod,
          });
          createdRuleIds.push(rule.id);
        }
      }

      const batch: ImportBatchState = {
        batchId,
        batchType: 'EXPENSES',
        cutOffDate,
        summary: `Categorized Expenses (${createdExpenseIds.length} rows, ${totalBHD.toFixed(3)} BHD)`,
        counts: {
          expensesCreated: createdExpenseIds.length,
          rulesSaved: createdRuleIds.length,
        },
        totalsBHD: { totalBHD: totalBHD.toNumber() },
        createdIds: {
          expenseIds: createdExpenseIds,
          journalEntryIds: createdJournalEntryIds,
          ruleIds: createdRuleIds,
        },
        rolledBack: false,
        createdAt: new Date().toISOString(),
      };
      await this.recordBatchInTx(tx, companyId, userId, batch);

      return { batch };
    });
  }

  /**
   * 5. Bank-Feed "Post & Match":
   * Directly posts a double-entry Journal Entry from an unmatched statement line
   * (with optional 10% Bahrain VAT split + Expense record + saved Merchant Rule)
   * and links the Bank GL line immediately inside one atomic transaction.
   */
  static async postUnmatchedBankLine(
    companyId: string,
    userId: string,
    input: CategorizeBankLineInput
  ) {
    await rawPrisma.$transaction(async (tx) => {
      const rec = await assertTenantOwned(
        tx.bankReconciliation.findFirst({
          where: { id: input.reconciliationId, companyId },
          include: { bankAccount: true },
        }),
        'Bank Reconciliation',
        input.reconciliationId
      );

      if (rec.status !== 'IN_PROGRESS') {
        throw new ConflictError('Reconciliation is already completed and locked.');
      }

      const stmtLine = await tx.bankReconciliationLine.findFirst({
        where: { id: input.lineId, reconciliationId: input.reconciliationId },
      });
      if (!stmtLine) {
        throw new NotFoundError('Bank Reconciliation Statement Line', input.lineId);
      }
      if (stmtLine.isMatched) {
        throw new ConflictError('Statement line is already matched.');
      }

      const targetAccount = await tx.account.findUnique({
        where: { companyId_code: { companyId, code: input.accountCode } },
      });
      if (!targetAccount || !targetAccount.isActive) {
        throw new BadRequestError(`Account '${input.accountCode}' does not exist or is inactive.`);
      }

      const signedAmount = BHDDecimal.roundBHD(stmtLine.amount);
      if (signedAmount.eq(0)) {
        throw new BadRequestError('Cannot post a zero-amount statement line.');
      }

      const absAmount = signedAmount.abs();
      let netAmount = absAmount;
      let vatAmount = new Decimal(0);
      if (input.hasVat) {
        netAmount = BHDDecimal.roundBHD(absAmount.div(new Decimal('1.1')));
        vatAmount = BHDDecimal.roundBHD(absAmount.minus(netAmount));
        await this.ensureVatInputAccountExists(companyId, tx);
      }

      const txDesc =
        input.description || stmtLine.description || stmtLine.reference || 'Bank feed transaction';
      const bankCode = rec.bankAccount.code;
      const isOutflow = signedAmount.lt(0);

      const lines: Array<{ accountCode: string; debit: Decimal; credit: Decimal; description?: string }> = [];
      if (isOutflow) {
        lines.push({
          accountCode: targetAccount.code,
          debit: netAmount,
          credit: new Decimal(0),
          description: txDesc,
        });
        if (vatAmount.gt(0)) {
          lines.push({
            accountCode: '2110',
            debit: vatAmount,
            credit: new Decimal(0),
            description: `VAT 10% on ${txDesc}`,
          });
        }
        lines.push({
          accountCode: bankCode,
          debit: new Decimal(0),
          credit: absAmount,
          description: `Bank outflow: ${txDesc}`,
        });
      } else {
        lines.push({
          accountCode: bankCode,
          debit: absAmount,
          credit: new Decimal(0),
          description: `Bank inflow: ${txDesc}`,
        });
        lines.push({
          accountCode: targetAccount.code,
          debit: new Decimal(0),
          credit: netAmount,
          description: txDesc,
        });
        if (vatAmount.gt(0)) {
          lines.push({
            accountCode: '2110',
            debit: new Decimal(0),
            credit: vatAmount,
            description: `Output VAT 10% on ${txDesc}`,
          });
        }
      }

      const entry = await JournalService.postEntry(
        {
          companyId,
          userId,
          description: `Bank Feed Post & Match: ${txDesc}`,
          referenceType: isOutflow ? 'EXPENSE' : 'BANK_FEED',
          referenceId: stmtLine.id,
          transactionDate: stmtLine.transactionDate,
          lines,
        },
        tx
      );

      if (isOutflow && input.createExpenseRecord) {
        const category = await this.ensureExpenseCategory(
          companyId,
          input.categoryName || targetAccount.name,
          targetAccount.code,
          tx
        );
        await tx.expense.create({
          data: {
            companyId,
            categoryId: category.id,
            journalEntryId: entry.id,
            amount: netAmount.toNumber(),
            taxAmount: vatAmount.toNumber(),
            total: absAmount.toNumber(),
            paymentMethod: 'BANK_TRANSFER',
            expenseDate: stmtLine.transactionDate,
            description: txDesc,
          },
        });
      }

      const matchingBankGlLine = entry.lines.find((l) => l.account.code === bankCode);
      if (!matchingBankGlLine) {
        throw new BadRequestError('Internal error: bank journal line missing after posting.');
      }

      await tx.bankReconciliationLine.update({
        where: { id: stmtLine.id },
        data: {
          journalLineId: matchingBankGlLine.id,
          isMatched: true,
          matchedAt: new Date(),
        },
      });

      if (input.saveRuleKeyword) {
        await this.upsertRuleInTx(tx, companyId, userId, {
          keyword: input.saveRuleKeyword,
          categoryName: input.categoryName || targetAccount.name,
          accountCode: targetAccount.code,
          defaultHasVat: input.hasVat,
          paymentMethod: 'BANK_TRANSFER',
        });
      }

      await ReconciliationService.recalculateHeaderInTx(tx, companyId, input.reconciliationId);
    });

    return ReconciliationService.getReconciliationById(companyId, input.reconciliationId);
  }

  /**
   * 6. List saved Merchant Keyword Rules for company.
   */
  static async listRules(companyId: string) {
    const logs = await rawPrisma.auditLog.findMany({
      where: {
        companyId,
        entityType: 'CategorizationRule',
        action: 'ONBOARDING_RULE',
      },
      orderBy: { timestamp: 'desc' },
      take: 250,
    });

    const deletedLogs = await rawPrisma.auditLog.findMany({
      where: {
        companyId,
        entityType: 'CategorizationRule',
        action: 'ONBOARDING_RULE_DELETED',
      },
      select: { entityId: true },
    });
    const deletedIds = new Set(deletedLogs.map((l) => l.entityId));

    return logs
      .filter((l) => !deletedIds.has(l.entityId))
      .map((l) => l.newState as unknown as RulePayload);
  }

  /**
   * 7. Create or update a Merchant Keyword Rule.
   */
  static async saveRule(
    companyId: string,
    userId: string,
    input: CreateRuleInput,
    overrideId?: string
  ) {
    const acc = await rawPrisma.account.findUnique({
      where: { companyId_code: { companyId, code: input.accountCode } },
    });
    if (!acc || !acc.isActive) {
      throw new BadRequestError(`Account '${input.accountCode}' does not exist or is inactive.`);
    }

    return this.upsertRuleInTx(rawPrisma, companyId, userId, input, overrideId);
  }

  /**
   * 8. Soft-delete a saved Merchant Keyword Rule (appends tombstone audit log).
   */
  static async deleteRule(companyId: string, userId: string, ruleId: string) {
    const existing = await rawPrisma.auditLog.findFirst({
      where: {
        companyId,
        entityType: 'CategorizationRule',
        entityId: ruleId,
        action: 'ONBOARDING_RULE',
      },
    });
    if (!existing) {
      throw new NotFoundError('Categorization Rule', ruleId);
    }

    await rawPrisma.auditLog.create({
      data: {
        companyId,
        userId,
        action: 'ONBOARDING_RULE_DELETED',
        entityType: 'CategorizationRule',
        entityId: ruleId,
        previousState: (existing.newState ?? Prisma.JsonNull) as Prisma.InputJsonValue,
      },
    });

    return { deleted: true, id: ruleId };
  }

  /**
   * 9. List Import Batches with rollback status.
   */
  static async listBatches(companyId: string, limit = 50) {
    const batchLogs = await rawPrisma.auditLog.findMany({
      where: {
        companyId,
        entityType: 'ImportBatch',
        action: 'ONBOARDING_BATCH',
      },
      orderBy: { timestamp: 'desc' },
      take: limit,
    });

    const rollbackLogs = await rawPrisma.auditLog.findMany({
      where: {
        companyId,
        entityType: 'ImportBatch',
        action: 'ONBOARDING_BATCH_ROLLED_BACK',
      },
      select: { entityId: true, timestamp: true },
    });
    const rollbackMap = new Map(rollbackLogs.map((l) => [l.entityId, l.timestamp.toISOString()]));

    return batchLogs.map((log) => {
      const state = log.newState as unknown as ImportBatchState;
      const rolledBackAt = rollbackMap.get(log.entityId) || state.rolledBackAt;
      return {
        ...state,
        rolledBack: Boolean(rolledBackAt),
        rolledBackAt: rolledBackAt ?? null,
      };
    });
  }

  /**
   * 10. Cleanly roll back a Month-1 Import Batch:
   * Reverses posted Journal Entries using strict GAAP reversals and deactivates/cancels batch subledgers.
   */
  static async rollbackBatch(companyId: string, userId: string, batchId: string) {
    return rawPrisma.$transaction(async (tx) => {
      const batchLog = await tx.auditLog.findFirst({
        where: {
          companyId,
          entityType: 'ImportBatch',
          entityId: batchId,
          action: 'ONBOARDING_BATCH',
        },
      });
      if (!batchLog) {
        throw new NotFoundError('Import Batch', batchId);
      }

      const alreadyRolledBack = await tx.auditLog.findFirst({
        where: {
          companyId,
          entityType: 'ImportBatch',
          entityId: batchId,
          action: 'ONBOARDING_BATCH_ROLLED_BACK',
        },
      });
      if (alreadyRolledBack) {
        throw new ConflictError('Import batch has already been rolled back.');
      }

      const state = batchLog.newState as unknown as ImportBatchState;
      const createdIds = state.createdIds ?? {};

      for (const jeId of createdIds.journalEntryIds ?? []) {
        const entry = await tx.journalEntry.findFirst({ where: { id: jeId, companyId } });
        if (entry && entry.status === 'POSTED' && !entry.reversalPairId) {
          await JournalService.reverseEntryInTx(
            tx,
            companyId,
            userId,
            jeId,
            `Rollback Month-1 Import Batch ${batchId.slice(0, 8)}`
          );
        }
      }

      if ((createdIds.invoiceIds ?? []).length > 0) {
        await tx.invoice.updateMany({
          where: { companyId, id: { in: createdIds.invoiceIds }, amountPaid: 0 },
          data: { status: 'CANCELLED' },
        });
      }

      if ((createdIds.purchaseBillIds ?? []).length > 0) {
        await tx.purchaseBill.updateMany({
          where: { companyId, id: { in: createdIds.purchaseBillIds }, paidAmount: 0 },
          data: { status: 'CANCELLED' },
        });
      }

      if ((createdIds.productIds ?? []).length > 0) {
        await tx.product.updateMany({
          where: { companyId, id: { in: createdIds.productIds } },
          data: { isActive: false, stockQuantity: 0 },
        });
      }

      if ((createdIds.expenseIds ?? []).length > 0) {
        await tx.expense.deleteMany({
          where: { companyId, id: { in: createdIds.expenseIds } },
        });
      }

      await tx.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'ONBOARDING_BATCH_ROLLED_BACK',
          entityType: 'ImportBatch',
          entityId: batchId,
          previousState: (batchLog.newState ?? Prisma.JsonNull) as Prisma.InputJsonValue,
          newState: {
            batchId,
            rolledBack: true,
            rolledBackAt: new Date().toISOString(),
          },
        },
      });

      return { batchId, rolledBack: true };
    });
  }
}
