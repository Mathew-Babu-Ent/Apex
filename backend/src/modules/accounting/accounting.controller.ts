import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import Decimal from 'decimal.js';
import { JournalService } from './journal.service.js';
import {
  createAccountSchema,
  postManualJournalEntrySchema,
  reverseJournalEntrySchema,
  editJournalEntrySchema,
  liquidityTransferSchema,
} from './accounting.schemas.js';
import { authenticate, requirePermissions } from '../rbac/rbac.guard.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { ConflictError } from '../../core/errors/app.error.js';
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

  // 2. Create Account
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
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = createAccountSchema.parse(request.body);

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

      const account = await rawPrisma.account.create({
        data: {
          companyId,
          code: validated.code,
          name: validated.name,
          category: validated.category,
          normalBalance: validated.normalBalance,
          parentId: validated.parentId,
        },
      });

      return reply.status(201).send({ account });
    }
  );

  // 3. List Journal Entries
  app.get(
    '/journals',
    {
      preHandler: [authenticate, requirePermissions('accounting.journal.view')],
      schema: {
        description: 'List posted journal entries with debits and credits breakdown',
        tags: ['Accounting'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            limit: { type: 'integer', default: 50 },
            offset: { type: 'integer', default: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { limit, offset } = request.query as { limit?: number; offset?: number };
      const bounded = clampPagination(limit, offset);
      const result = await JournalService.listEntries(companyId, bounded.limit, bounded.offset);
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

      const entry = await JournalService.postEntry({
        companyId,
        userId,
        description: validated.description,
        referenceType: 'MANUAL',
        transactionDate: validated.transactionDate ? new Date(validated.transactionDate) : new Date(),
        lines: validated.lines.map((l) => ({
          accountCode: l.accountCode,
          debit: new Decimal(l.debit),
          credit: new Decimal(l.credit),
          description: l.description,
        })),
      });

      return reply.status(201).send({ entry });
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
            transactionDate: { type: 'string', format: 'date-time' },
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
};
