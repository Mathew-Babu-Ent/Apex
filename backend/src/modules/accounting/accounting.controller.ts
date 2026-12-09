import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import Decimal from 'decimal.js';
import { JournalService } from './journal.service.js';
import { AccountGroupService } from './account-group.service.js';
import {
  createAccountSchema,
  updateAccountSchema,
  createAccountGroupSchema,
  updateAccountGroupSchema,
  postManualJournalEntrySchema,
  reverseJournalEntrySchema,
  editJournalEntrySchema,
  liquidityTransferSchema,
} from './accounting.schemas.js';
import { authenticate, requirePermissions } from '../rbac/rbac.guard.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { BadRequestError, ConflictError, ForbiddenError } from '../../core/errors/app.error.js';
import { assertTenantOwned, clampPagination } from '../../core/security/security.middleware.js';

export const accountingRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Get Chart of Accounts
  app.get(
    '/accounts',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.view')],
      schema: {
        description: 'Get company Chart of Accounts organized by category',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const [accounts, totals] = await Promise.all([
        rawPrisma.account.findMany({
          where: { companyId },
          include: {
            group: {
              select: { id: true, name: true, code: true, rootType: true, reportType: true },
            },
          },
          orderBy: [{ category: 'asc' }, { code: 'asc' }],
        }),
        rawPrisma.journalLine.groupBy({
          by: ['accountId'],
          where: {
            journalEntry: { companyId, status: { in: ['POSTED', 'REVERSED'] } },
          },
          _sum: { debit: true, credit: true },
        }),
      ]);

      const balanceByAccountId = new Map<string, { debit: Decimal; credit: Decimal }>();
      for (const row of totals) {
        balanceByAccountId.set(row.accountId, {
          debit: new Decimal((row._sum.debit ?? 0).toString()),
          credit: new Decimal((row._sum.credit ?? 0).toString()),
        });
      }

      const enriched = accounts.map((acc) => {
        const sums = balanceByAccountId.get(acc.id) ?? {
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

      return reply.send({ accounts: enriched });
    }
  );

  // 2. Create Account (with optional atomic Opening Balance journal entry)
  app.post(
    '/accounts',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.manage')],
      schema: {
        description: 'Create a new ledger account in the Chart of Accounts',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['code', 'name', 'category', 'normalBalance'],
          properties: {
            code: { type: 'string', example: '6070' },
            name: { type: 'string', example: 'Consulting & Legal Expenses' },
            category: { type: 'string', enum: ['ASSET', 'LIABILITY', 'EQUITY', 'REVENUE', 'EXPENSE'], example: 'EXPENSE' },
            normalBalance: { type: 'string', enum: ['DEBIT', 'CREDIT'], example: 'DEBIT' },
            parentId: { type: 'string', format: 'uuid' },
            openingBalance: { type: 'number', minimum: 0, example: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createAccountSchema.parse(request.body);
      const openingBal = BHDDecimal.roundBHD(new Decimal(validated.openingBalance ?? 0));

      if (openingBal.gt(0) && validated.code === '3010') {
        throw new BadRequestError('Post a manual journal entry against an asset or liability account instead of setting an opening balance on 3010 itself.');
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

      if (validated.groupId) {
        await assertTenantOwned(
          rawPrisma.accountGroup.findFirst({ where: { id: validated.groupId, companyId } }),
          'Account Group',
          validated.groupId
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
            groupId: validated.groupId,
          },
        });

        let journalEntryNumber: string | null = null;
        if (openingBal.gt(0)) {
          const isDebitNormal = validated.normalBalance === 'DEBIT';
          const je = await JournalService.postEntry(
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
          journalEntryNumber = je.entryNumber;
        }

        await tx.auditLog.create({
          data: {
            companyId,
            userId,
            action: 'ACCOUNT_CREATED',
            entityType: 'Account',
            entityId: account.id,
            newState: {
              code: account.code,
              name: account.name,
              category: account.category,
              openingBalance: openingBal.toNumber(),
              journalEntryNumber,
            },
          },
        });

        return {
          ...account,
          balance: openingBal.toNumber(),
          journalEntryNumber,
        };
      });

      return reply.status(201).send({ account: result });
    }
  );

  // 2b. Update Account Metadata or Active Status
  app.patch(
    '/accounts/:id',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.manage')],
      schema: {
        description: 'Rename, update classification (if unposted), or toggle active state of a Chart of Accounts ledger',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
        body: {
          type: 'object',
          properties: {
            name: { type: 'string' },
            category: { type: 'string', enum: ['ASSET', 'LIABILITY', 'EQUITY', 'REVENUE', 'EXPENSE'] },
            normalBalance: { type: 'string', enum: ['DEBIT', 'CREDIT'] },
            isActive: { type: 'boolean' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = updateAccountSchema.parse(request.body || {});

      const updated = await rawPrisma.$transaction(async (tx) => {
        const account = await assertTenantOwned(
          tx.account.findFirst({ where: { id, companyId } }),
          'Account',
          id
        );

        if (validated.isActive === false && account.isSystem) {
          throw new BadRequestError(`System control account ${account.code} (${account.name}) cannot be deactivated.`);
        }

        const changesClassification =
          (validated.category && validated.category !== account.category) ||
          (validated.normalBalance && validated.normalBalance !== account.normalBalance);

        if (changesClassification) {
          const lineCount = await tx.journalLine.count({ where: { accountId: id } });
          if (lineCount > 0) {
            throw new BadRequestError(
              `Cannot change Category or Normal Balance of ${account.code} because ${lineCount} posted journal line(s) exist.`
            );
          }
        }

        if (validated.groupId !== undefined && validated.groupId !== null) {
          await assertTenantOwned(
            tx.accountGroup.findFirst({ where: { id: validated.groupId, companyId } }),
            'Account Group',
            validated.groupId
          );
        }

        const saved = await tx.account.update({
          where: { id },
          data: {
            name: validated.name ?? account.name,
            category: validated.category ?? account.category,
            normalBalance: validated.normalBalance ?? account.normalBalance,
            groupId: validated.groupId === undefined ? account.groupId : validated.groupId,
            isActive: validated.isActive ?? account.isActive,
          },
        });

        await tx.auditLog.create({
          data: {
            companyId,
            userId,
            action: 'ACCOUNT_UPDATED',
            entityType: 'Account',
            entityId: id,
            previousState: { name: account.name, category: account.category, isActive: account.isActive },
            newState: { name: saved.name, category: saved.category, isActive: saved.isActive },
          },
        });

        return saved;
      });

      return reply.send({ account: updated });
    }
  );

  // 2c. Delete Unused Custom Account
  app.delete(
    '/accounts/:id',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.manage')],
      schema: {
        description: 'Delete a custom Chart of Accounts ledger that has no posted transactions',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;

      await rawPrisma.$transaction(async (tx) => {
        const account = await assertTenantOwned(
          tx.account.findFirst({ where: { id, companyId } }),
          'Account',
          id
        );

        if (account.isSystem) {
          throw new BadRequestError(`System control account ${account.code} (${account.name}) cannot be deleted.`);
        }

        const [lineCount, catCount, billCount] = await Promise.all([
          tx.journalLine.count({ where: { accountId: id } }),
          tx.expenseCategory.count({ where: { defaultAccountId: id } }),
          tx.purchaseBill.count({ where: { expenseAccountId: id } }),
        ]);

        if (lineCount > 0 || catCount > 0 || billCount > 0) {
          throw new BadRequestError(
            `Cannot delete ${account.code} because it has posted ledger lines or linked categories/bills. Deactivate it via Edit instead.`
          );
        }

        await tx.account.delete({ where: { id } });

        await tx.auditLog.create({
          data: {
            companyId,
            userId,
            action: 'ACCOUNT_DELETED',
            entityType: 'Account',
            entityId: id,
            previousState: { code: account.code, name: account.name, category: account.category },
          },
        });
      });

      return reply.send({ deleted: true, accountId: id });
    }
  );

  // 3. List Journal Entries
  app.get(
    '/journals',
    {
      preHandler: [authenticate, requirePermissions('accounting.journal.view')],
      schema: {
        description: 'List posted journal entries with debits and credits breakdown, search, and date filters',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            limit: { type: 'integer', default: 50 },
            offset: { type: 'integer', default: 0 },
            search: { type: 'string' },
            startDate: { type: 'string' },
            endDate: { type: 'string' },
            status: { type: 'string' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { limit, offset, search, startDate, endDate, status } = request.query as {
        limit?: number;
        offset?: number;
        search?: string;
        startDate?: string;
        endDate?: string;
        status?: string;
      };
      const bounded = clampPagination(limit, offset);
      const result = await JournalService.listEntries(companyId, bounded.limit, bounded.offset, {
        search,
        startDate: startDate ? new Date(startDate) : undefined,
        endDate: endDate ? new Date(endDate) : undefined,
        status,
      });
      return reply.send(result);
    }
  );

  // 4. Get Journal Entry By ID
  app.get(
    '/journals/:id',
    {
      preHandler: [authenticate, requirePermissions('accounting.journal.view')],
      schema: {
        description: 'Get single journal entry with line items and reversal references',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const entry = await JournalService.getEntryById(companyId, id);
      return reply.send({ entry });
    }
  );

  // 5. Post Manual Adjusting Journal Entry
  app.post(
    '/journals/manual',
    {
      preHandler: [authenticate, requirePermissions('accounting.journal.post')],
      schema: {
        description: 'Post an authorized manual adjusting journal entry (strictly balanced)',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['description', 'lines'],
          properties: {
            description: { type: 'string', example: 'Depreciation adjustment for Q1' },
            lines: {
              type: 'array',
              items: {
                type: 'object',
                required: ['accountCode', 'debit', 'credit'],
                properties: {
                  accountCode: { type: 'string', example: '6010' },
                  debit: { type: 'number', example: 150.0 },
                  credit: { type: 'number', example: 0 },
                  description: { type: 'string', example: 'Rent allocation' },
                },
              },
            },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = postManualJournalEntrySchema.parse(request.body);

      if (validated.linkOperational) {
        const perms = request.tenantContext?.permissions ?? [];
        const hasPerm = (key: string) => perms.includes('*') || perms.includes(key);
        const requiredPerm =
          validated.linkOperational.kind === 'EXPENSE'
            ? 'expenses.create'
            : validated.linkOperational.kind === 'PURCHASE_BILL'
              ? 'purchases.create'
              : 'invoicing.create';
        if (!hasPerm(requiredPerm)) {
          throw new ForbiddenError(`Missing required permission: ${requiredPerm}`);
        }
      }

      const { entry, linkedRecord } = await JournalService.postManualEntry({
        companyId,
        userId,
        description: validated.description,
        transactionDate: validated.transactionDate ? new Date(validated.transactionDate) : new Date(),
        lines: validated.lines.map((l) => ({
          accountCode: l.accountCode,
          debit: new Decimal(l.debit),
          credit: new Decimal(l.credit),
          description: l.description,
          partyId: l.partyId ?? undefined,
          partyLedgerId: l.partyLedgerId ?? undefined,
        })),
        linkOperational: validated.linkOperational ?? undefined,
      });

      return reply.status(201).send({ entry, linkedRecord });
    }
  );

  // 6. Reverse Journal Entry
  app.post(
    '/journals/:id/reverse',
    {
      preHandler: [authenticate, requirePermissions('accounting.journal.reverse')],
      schema: {
        description: 'Reverse a posted journal entry with an immutable compensating entry',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
        body: {
          type: 'object',
          required: ['reason'],
          properties: {
            reason: { type: 'string', example: 'Invoice voided due to billing error' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = reverseJournalEntrySchema.parse(request.body);

      const result = await JournalService.reverseEntry(companyId, userId, id, validated.reason);
      return reply.send(result);
    }
  );

  // 7. Edit Posted Journal Entry (Double-Entry Invariant + Audit History)
  app.patch(
    '/journals/:id',
    {
      preHandler: [authenticate, requirePermissions('accounting.journal.edit')],
      schema: {
        description: 'Edit a posted journal entry with strictly balanced debits/credits and mandatory audit reason',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
        body: {
          type: 'object',
          required: ['lines', 'reasonNote'],
          properties: {
            description: { type: 'string', example: 'Corrected utility bill allocation' },
            transactionDate: { type: 'string' },
            reasonNote: { type: 'string', example: 'Rectifying electricity allocation between branches' },
            lines: {
              type: 'array',
              items: {
                type: 'object',
                required: ['accountCode', 'debit', 'credit'],
                properties: {
                  accountCode: { type: 'string', example: '6030' },
                  debit: { type: 'number', example: 120.0 },
                  credit: { type: 'number', example: 0 },
                  description: { type: 'string', example: 'Adjusted EWA expense' },
                },
              },
            },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = editJournalEntrySchema.parse(request.body);

      const updated = await JournalService.editEntry({
        companyId,
        userId,
        entryId: id,
        description: validated.description,
        transactionDate: validated.transactionDate ? new Date(validated.transactionDate) : undefined,
        reasonNote: validated.reasonNote,
        lines: validated.lines.map((l) => ({
          accountCode: l.accountCode,
          debit: new Decimal(l.debit),
          credit: new Decimal(l.credit),
          description: l.description,
          partyId: l.partyId ?? undefined,
          partyLedgerId: l.partyLedgerId ?? undefined,
        })),
      });

      return reply.send({ entry: updated });
    }
  );

  // 8. Get Journal Entry Audit Revision History
  app.get(
    '/journals/:id/audit-history',
    {
      preHandler: [authenticate, requirePermissions('accounting.audit.view')],
      schema: {
        description: 'Get immutable audit trail of who modified this journal entry, when, why, and prior snapshots',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const history = await JournalService.getAuditHistory(companyId, id);
      return reply.send(history);
    }
  );

  // 9. Liquidity Transfer (Cash <-> Bank Internal Balancing Transfer)
  app.post(
    '/transfers',
    {
      preHandler: [authenticate, requirePermissions('accounting.transfers')],
      schema: {
        description: 'Execute internal liquidity transfer between Cash (1010) and Bank (1020) accounts',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['fromAccountCode', 'toAccountCode', 'amount'],
          properties: {
            fromAccountCode: { type: 'string', example: '1010' },
            toAccountCode: { type: 'string', example: '1020' },
            amount: { type: 'number', example: 500.0 },
            description: { type: 'string', example: 'Deposit cash sales into NBB checking account' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = liquidityTransferSchema.parse(request.body);

      const entry = await JournalService.transferLiquidity({
        companyId,
        userId,
        fromAccountCode: validated.fromAccountCode,
        toAccountCode: validated.toAccountCode,
        amount: new Decimal(validated.amount),
        description: validated.description,
      });

      return reply.status(201).send({ entry });
    }
  );

  // 10. Get Account Ledger Lines (for Accounts / Ledger Detail subpage)
  app.get(
    '/accounts/:id/ledger',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.view')],
      schema: {
        description: 'Get chronological ledger transactions for a specific account with running totals',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
        querystring: {
          type: 'object',
          properties: {
            startDate: { type: 'string', format: 'date' },
            endDate: { type: 'string', format: 'date' },
            limit: { type: 'integer', default: 50 },
            offset: { type: 'integer', default: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const query = request.query as {
        startDate?: string;
        endDate?: string;
        limit?: number;
        offset?: number;
      };

      const bounded = clampPagination(query.limit, query.offset);
      const ledger = await JournalService.getAccountLedger(companyId, id, {
        startDate: query.startDate ? new Date(query.startDate) : undefined,
        endDate: query.endDate ? new Date(query.endDate) : undefined,
        limit: bounded.limit,
        offset: bounded.offset,
      });

      return reply.send(ledger);
    }
  );

  // 9. Get Account Hierarchy Tree (Account Groups + GL Accounts + Party Sub-Ledgers + AR/AP Reconciliation)
  app.get(
    '/groups/tree',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.view')],
      schema: {
        description: 'Get hierarchical Chart of Accounts grouped under AccountGroups with AR/AP Party Subledgers',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const tree = await AccountGroupService.getHierarchyTree(companyId);
      return reply.send(tree);
    }
  );

  // 10. Create Custom Account Sub-Group
  app.post(
    '/groups',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.manage')],
      schema: {
        description: 'Create a custom Account Group under an existing group within the same root classification',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createAccountGroupSchema.parse(request.body);
      const group = await AccountGroupService.createGroup(companyId, validated);
      await rawPrisma.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'ACCOUNT_GROUP_CREATED',
          entityType: 'AccountGroup',
          entityId: group.id,
          newState: { name: group.name, rootType: group.rootType, parentGroupId: group.parentGroupId },
        },
      });
      return reply.status(201).send({ group });
    }
  );

  // 11. Update Custom Account Group
  app.patch(
    '/groups/:id',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.manage')],
      schema: {
        description: 'Rename, reparent (within same root type), or reorder an Account Group',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = updateAccountGroupSchema.parse(request.body || {});
      const group = await AccountGroupService.updateGroup(companyId, id, validated);
      await rawPrisma.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'ACCOUNT_GROUP_UPDATED',
          entityType: 'AccountGroup',
          entityId: group.id,
          newState: { name: group.name, parentGroupId: group.parentGroupId, isActive: group.isActive },
        },
      });
      return reply.send({ group });
    }
  );

  // 12. Delete Empty Custom Account Group
  app.delete(
    '/groups/:id',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.manage')],
      schema: {
        description: 'Delete a non-system Account Group that has no child groups or accounts',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const result = await AccountGroupService.deleteGroup(companyId, id);
      await rawPrisma.auditLog.create({
        data: {
          companyId,
          userId,
          action: 'ACCOUNT_GROUP_DELETED',
          entityType: 'AccountGroup',
          entityId: id,
          newState: result,
        },
      });
      return reply.send(result);
    }
  );
};
