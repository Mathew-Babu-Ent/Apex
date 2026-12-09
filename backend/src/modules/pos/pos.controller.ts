import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { PosService } from './pos.service.js';
import { openSessionSchema, closeSessionSchema, checkoutSchema, refundSaleSchema } from './pos.schemas.js';
import { authenticate, requireAnyPermission, requirePermissions } from '../rbac/rbac.guard.js';
import { clampPagination, enforceCriticalClientLock } from '../../core/security/security.middleware.js';

export const posRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Open POS Shift Session (enforces Day-3 critical client update lock at shift start)
  app.post(
    '/sessions/open',
    {
      preHandler: [enforceCriticalClientLock, authenticate, requirePermissions('sales.create')],
      schema: {
        description: 'Open a new cashier register shift with starting cash float',
        tags: ['Point of Sale (POS)'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          properties: {
            openingFloat: { type: 'number', example: 50.0, default: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const cashierId = request.tenantContext!.userId;
      const validated = openSessionSchema.parse(request.body || {});
      const session = await PosService.openSession(companyId, cashierId, validated);
      return reply.status(201).send({ session });
    }
  );

  // 2. Close POS Shift Session
  app.post(
    '/sessions/:id/close',
    {
      preHandler: [authenticate, requirePermissions('sales.create')],
      schema: {
        description: 'Close cashier shift and reconcile drawer cash against sales',
        tags: ['Point of Sale (POS)'],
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
          required: ['closingCash'],
          properties: {
            closingCash: { type: 'number', example: 250.5 },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const cashierId = request.tenantContext!.userId;
      const perms = request.tenantContext!.permissions || [];
      const allowSupervisorOverride = perms.includes('sales.refund') || perms.includes('company.members');
      const validated = closeSessionSchema.parse(request.body);
      const result = await PosService.closeSession(
        companyId,
        id,
        cashierId,
        validated,
        allowSupervisorOverride
      );
      return reply.send(result);
    }
  );

  // 3. POS Checkout (Atomic Sale, Inventory Relief, Accounting)
  app.post(
    '/checkout',
    {
      preHandler: [authenticate, requirePermissions('sales.create')],
      schema: {
        description: 'Atomic POS sale checkout with inventory relief and automated double-entry ledger posting',
        tags: ['Point of Sale (POS)'],
        security: [{ bearerAuth: [] }],
        headers: {
          type: 'object',
          properties: {
            'idempotency-key': { type: 'string', description: 'Unique UUID idempotency key to prevent double charging' },
          },
        },
        body: {
          type: 'object',
          required: ['items', 'payments'],
          properties: {
            sessionId: { type: 'string', format: 'uuid' },
            customerId: { type: 'string', format: 'uuid' },
            items: {
              type: 'array',
              items: {
                type: 'object',
                required: ['productId', 'quantity'],
                properties: {
                  productId: { type: 'string', format: 'uuid' },
                  quantity: { type: 'number', example: 2 },
                  discount: { type: 'number', example: 0 },
                },
              },
            },
            payments: {
              type: 'array',
              items: {
                type: 'object',
                required: ['method', 'amount'],
                properties: {
                  method: { type: 'string', enum: ['CASH', 'CARD', 'BENEFIT_PAY', 'CREDIT'], example: 'CASH' },
                  amount: { type: 'number', example: 19.8 },
                  reference: { type: 'string', example: 'POS-TX-9988' },
                },
              },
            },
            discountTotal: { type: 'number', example: 0, default: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const cashierId = request.tenantContext!.userId;
      const idempotencyKey = request.headers['idempotency-key'] as string | undefined;

      const validated = checkoutSchema.parse(request.body);
      const result = await PosService.checkout(companyId, cashierId, validated, idempotencyKey);
      return reply.status(201).send(result);
    }
  );

  // 4. List Past Sales
  app.get(
    '/sales',
    {
      preHandler: [authenticate, requirePermissions('sales.view')],
      schema: {
        description: 'List retail sales with receipts and line items',
        tags: ['Point of Sale (POS)'],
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
      const result = await PosService.listSales(companyId, bounded.limit, bounded.offset);
      return reply.send(result);
    }
  );

  // 5. Get Sale By ID
  app.get(
    '/sales/:id',
    {
      preHandler: [authenticate, requirePermissions('sales.view')],
      schema: {
        description: 'Get single sale details with receipt items and payment splits',
        tags: ['Point of Sale (POS)'],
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
      const sale = await PosService.getSaleById(companyId, id);
      return reply.send({ sale });
    }
  );

  // 6. Process POS Return / Refund
  app.post(
    '/sales/:id/refund',
    {
      preHandler: [authenticate, requireAnyPermission('sales.refund', 'sales.create')],
      schema: {
        description: 'Process a full or partial POS return/refund with optional inventory restock and GL reversal',
        tags: ['Point of Sale (POS)'],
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
      const validated = refundSaleSchema.parse(request.body);
      const result = await PosService.refundSale(companyId, userId, id, validated);
      return reply.send(result);
    }
  );
};
