import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { clampPagination } from '../../core/security/security.middleware.js';
import { authenticate, requireAnyPermission, requirePermissions } from '../rbac/rbac.guard.js';
import { ReconciliationService } from './reconciliation.service.js';
import {
  completeReconciliationSchema,
  createReconciliationSchema,
  importStatementSchema,
  listReconciliationsQuerySchema,
  matchLineSchema,
} from './reconciliation.schemas.js';

export const reconciliationRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. List Bank Reconciliations
  app.get(
    '/reconciliations',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.view')],
      schema: {
        description: 'List bank reconciliation sessions with match counts and BHD discrepancies',
        tags: ['Bank Reconciliation'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = listReconciliationsQuerySchema.parse(request.query || {});
      const bounded = clampPagination(query.limit, query.offset);
      const result = await ReconciliationService.listReconciliations(companyId, {
        bankAccountId: query.bankAccountId,
        status: query.status,
        limit: bounded.limit,
        offset: bounded.offset,
      });
      return reply.send(result);
    }
  );

  // 2. Get Reconciliation Detail + Unmatched GL Entries
  app.get(
    '/reconciliations/:id',
    {
      preHandler: [authenticate, requirePermissions('accounting.accounts.view')],
      schema: {
        description: 'Get full bank reconciliation details, imported lines, and unmatched Bank GL journal lines',
        tags: ['Bank Reconciliation'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { id } = request.params as { id: string };
      const detail = await ReconciliationService.getReconciliationById(companyId, id);
      return reply.send(detail);
    }
  );

  // 3. Create Reconciliation Session (with optional CSV/OFX import + auto-match)
  app.post(
    '/reconciliations',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.journal.post', 'accounting.accounts.manage')],
      schema: {
        description: 'Start a bank reconciliation session (with optional CSV/OFX statement upload and auto-matching)',
        tags: ['Bank Reconciliation'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createReconciliationSchema.parse(request.body);
      const detail = await ReconciliationService.createReconciliation(companyId, userId, validated);
      return reply.status(201).send(detail);
    }
  );

  // 4. Import Additional Statement Lines (CSV/OFX)
  app.post(
    '/reconciliations/:id/import',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.journal.post', 'accounting.accounts.manage')],
      schema: {
        description: 'Import CSV or OFX statement lines into an IN_PROGRESS reconciliation session',
        tags: ['Bank Reconciliation'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const validated = importStatementSchema.parse(request.body);
      const detail = await ReconciliationService.importStatementLines(companyId, userId, id, validated);
      return reply.status(201).send(detail);
    }
  );

  // 5. Run Deterministic Auto-Match Pass
  app.post(
    '/reconciliations/:id/auto-match',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.journal.post', 'accounting.accounts.manage')],
      schema: {
        description: 'Run exact-amount 1-to-1 auto-matching between imported statement lines and Bank GL lines',
        tags: ['Bank Reconciliation'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const result = await ReconciliationService.autoMatch(companyId, userId, id);
      return reply.send(result);
    }
  );

  // 6. Manually Match / Unmatch a Statement Line
  app.patch(
    '/reconciliations/:id/lines/:lineId/match',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.journal.post', 'accounting.accounts.manage')],
      schema: {
        description: 'Manually link or unlink a statement line against a posted Bank GL journal line',
        tags: ['Bank Reconciliation'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id, lineId } = request.params as { id: string; lineId: string };
      const validated = matchLineSchema.parse(request.body);
      const detail = await ReconciliationService.matchLine(companyId, userId, id, lineId, validated.journalLineId);
      return reply.send(detail);
    }
  );

  // 7. Complete & Lock Reconciliation (Enforces difference == 0.000 & zero unmatched rows)
  app.post(
    '/reconciliations/:id/complete',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.journal.post', 'accounting.accounts.manage')],
      schema: {
        description: 'Finalize and lock a balanced bank reconciliation (difference must equal BHD 0.000)',
        tags: ['Bank Reconciliation'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const validated = completeReconciliationSchema.parse(request.body || {});
      const detail = await ReconciliationService.completeReconciliation(companyId, userId, id, validated.notes);
      return reply.send(detail);
    }
  );

  // 8. Delete Draft Reconciliation
  app.delete(
    '/reconciliations/:id',
    {
      preHandler: [authenticate, requireAnyPermission('accounting.journal.post', 'accounting.accounts.manage')],
      schema: {
        description: 'Delete an IN_PROGRESS bank reconciliation session',
        tags: ['Bank Reconciliation'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const result = await ReconciliationService.deleteReconciliation(companyId, userId, id);
      return reply.send(result);
    }
  );
};
