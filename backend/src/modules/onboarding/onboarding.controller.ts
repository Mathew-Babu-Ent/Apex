import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { clampPagination } from '../../core/security/security.middleware.js';
import { authenticate, requireAnyPermission, requirePermissions } from '../rbac/rbac.guard.js';
import {
  categorizeBankLineSchema,
  createRuleSchema,
  importCategorizedExpensesSchema,
  importInventorySchema,
  importSubledgersSchema,
  openingTrialBalanceSchema,
} from './onboarding.schemas.js';
import { OnboardingService } from './onboarding.service.js';

export const onboardingRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Opening Trial Balance Import
  app.post(
    '/trial-balance',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.journal.post', 'accounting.accounts.manage')],
      schema: {
        description: 'Post Month-1 Opening Trial Balance as of cut-off date',
        tags: ['Month-1 Onboarding'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { companyId, userId } = request.tenantContext!;
      const body = openingTrialBalanceSchema.parse(request.body);
      const result = await OnboardingService.importOpeningTrialBalance(companyId, userId, body);
      return reply.status(201).send(result);
    }
  );

  // 2. Opening Customer AR & Supplier AP Subledger Import
  app.post(
    '/subledgers',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.journal.post', 'invoicing.create')],
      schema: {
        description: 'Import Customer open AR & Supplier open AP balances as of cut-off date',
        tags: ['Month-1 Onboarding'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { companyId, userId } = request.tenantContext!;
      const body = importSubledgersSchema.parse(request.body);
      const result = await OnboardingService.importSubledgers(companyId, userId, body);
      return reply.status(201).send(result);
    }
  );

  // 3. Opening Inventory & Valuation Import
  app.post(
    '/inventory',
    {
      preHandler: [authenticate, requireAnyPermission('inventory.manage', 'accounting.journal.post')],
      schema: {
        description: 'Import Opening Inventory SKUs and opening stock valuation',
        tags: ['Month-1 Onboarding'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { companyId, userId } = request.tenantContext!;
      const body = importInventorySchema.parse(request.body);
      const result = await OnboardingService.importInventory(companyId, userId, body);
      return reply.status(201).send(result);
    }
  );

  // 4. Messy Spreadsheet Expenses Normalization + Keyword Rule Learning
  app.post(
    '/expenses',
    {
      preHandler: [authenticate, requireAnyPermission('expenses.manage', 'accounting.journal.post')],
      schema: {
        description: 'Normalize and post categorized Month-1 expenses and optional auto-rules',
        tags: ['Month-1 Onboarding'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { companyId, userId } = request.tenantContext!;
      const body = importCategorizedExpensesSchema.parse(request.body);
      const result = await OnboardingService.importCategorizedExpenses(companyId, userId, body);
      return reply.status(201).send(result);
    }
  );

  // 5. Bank Reconciliation "Post & Match" Categorizer
  app.post(
    '/bank-feed/post-and-match',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.journal.post', 'accounting.accounts.manage')],
      schema: {
        description: 'Post a GL Journal Entry for an unmatched bank statement line and match it atomically',
        tags: ['Month-1 Onboarding', 'Bank Reconciliation'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { companyId, userId } = request.tenantContext!;
      const body = categorizeBankLineSchema.parse(request.body);
      const detail = await OnboardingService.postUnmatchedBankLine(companyId, userId, body);
      return reply.status(201).send(detail);
    }
  );

  // 6. Saved Merchant Keyword Rules CRUD
  app.get(
    '/rules',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.view')],
      schema: {
        description: 'List saved bank-feed and expense categorization keyword rules',
        tags: ['Month-1 Onboarding'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { companyId } = request.tenantContext!;
      const rules = await OnboardingService.listRules(companyId);
      return reply.send({ rules });
    }
  );

  app.post(
    '/rules',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.accounts.manage', 'expenses.manage')],
      schema: {
        description: 'Create or update a merchant keyword categorization rule',
        tags: ['Month-1 Onboarding'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { companyId, userId } = request.tenantContext!;
      const body = createRuleSchema.parse(request.body);
      const rule = await OnboardingService.saveRule(companyId, userId, body);
      return reply.status(201).send(rule);
    }
  );

  app.delete(
    '/rules/:id',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.accounts.manage', 'expenses.manage')],
      schema: {
        description: 'Delete a saved merchant keyword rule',
        tags: ['Month-1 Onboarding'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { companyId, userId } = request.tenantContext!;
      const { id } = request.params as { id: string };
      const result = await OnboardingService.deleteRule(companyId, userId, id);
      return reply.send(result);
    }
  );

  // 7. Import Batch History + Reversible Rollback
  app.get(
    '/batches',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.view')],
      schema: {
        description: 'List Month-1 import batches and rollback status',
        tags: ['Month-1 Onboarding'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { companyId } = request.tenantContext!;
      const q = (request.query || {}) as { limit?: unknown };
      const bounded = clampPagination(Number(q.limit || 50), 0);
      const batches = await OnboardingService.listBatches(companyId, bounded.limit);
      return reply.send({ batches });
    }
  );

  app.post(
    '/batches/:id/rollback',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.journal.post', 'accounting.accounts.manage')],
      schema: {
        description: 'Reverse a Month-1 import batch and cancel its uncollected subledger entries',
        tags: ['Month-1 Onboarding'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { companyId, userId } = request.tenantContext!;
      const { id } = request.params as { id: string };
      const result = await OnboardingService.rollbackBatch(companyId, userId, id);
      return reply.send(result);
    }
  );
};
