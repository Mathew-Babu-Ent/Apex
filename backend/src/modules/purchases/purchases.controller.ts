import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { PurchasesService } from './purchases.service.js';
import { createPurchaseBillSchema, recordBillPaymentSchema } from './purchases.schemas.js';
import { authenticate, requirePermissions } from '../rbac/rbac.guard.js';
import { clampPagination } from '../../core/security/security.middleware.js';

export const purchasesRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. List Purchase Bills
  app.get(
    '/purchases',
    {
      preHandler: [authenticate, requirePermissions('purchases.view')],
      schema: {
        description: 'List supplier purchase bills with payment status and totals',
        tags: ['Purchases & Operations'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            supplierId: { type: 'string', format: 'uuid' },
            status: { type: 'string', enum: ['DRAFT', 'PENDING', 'PAID', 'OVERDUE', 'CANCELLED'] },
            startDate: { type: 'string', format: 'date' },
            endDate: { type: 'string', format: 'date' },
            limit: { type: 'integer', default: 50 },
            offset: { type: 'integer', default: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = request.query as {
        supplierId?: string;
        status?: any;
        startDate?: string;
        endDate?: string;
        limit?: number;
        offset?: number;
      };

      const bounded = clampPagination(query.limit, query.offset);
      const result = await PurchasesService.listBills(companyId, {
        supplierId: query.supplierId,
        status: query.status,
        startDate: query.startDate ? new Date(query.startDate) : undefined,
        endDate: query.endDate ? new Date(query.endDate) : undefined,
        limit: bounded.limit,
        offset: bounded.offset,
      });

      return reply.send(result);
    }
  );

  // 2. Get Single Purchase Bill
  app.get(
    '/purchases/:id',
    {
      preHandler: [authenticate, requirePermissions('purchases.view')],
      schema: {
        description: 'Get full details of a supplier purchase bill including itemized lines and journal entry',
        tags: ['Purchases & Operations'],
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
      const bill = await PurchasesService.getBillById(companyId, id);
      return reply.send({ bill });
    }
  );

  // 3. Create Purchase Bill (Logs Expense in Ledger)
  app.post(
    '/purchases',
    {
      preHandler: [authenticate, requirePermissions('purchases.create')],
      schema: {
        description: 'Record a new purchase bill from a vendor/supplier and post balancing journal entries',
        tags: ['Purchases & Operations'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['supplierId', 'items'],
          properties: {
            supplierId: { type: 'string', format: 'uuid' },
            billDate: { type: 'string' },
            dueDate: { type: 'string' },
            paymentSource: { type: 'string', enum: ['CASH', 'BANK', 'CREDIT'], default: 'CREDIT' },
            expenseAccountId: { type: 'string', format: 'uuid' },
            notes: { type: 'string' },
            items: {
              type: 'array',
              items: {
                type: 'object',
                required: ['description', 'quantity', 'unitCost'],
                properties: {
                  productId: { type: 'string', format: 'uuid' },
                  description: { type: 'string' },
                  quantity: { type: 'number', minimum: 0.001 },
                  unitCost: { type: 'number', minimum: 0 },
                  taxRate: { type: 'number', default: 0.10 },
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
      const validated = createPurchaseBillSchema.parse(request.body);

      const bill = await PurchasesService.createBill(companyId, userId, validated);
      return reply.status(201).send({ bill });
    }
  );

  // 4. Record Payment against Bill
  app.post(
    '/purchases/:id/pay',
    {
      preHandler: [authenticate, requirePermissions('purchases.pay')],
      schema: {
        description: 'Record cash or bank payment disbursement against an outstanding bill',
        tags: ['Purchases & Operations'],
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
          required: ['amount', 'paymentSource'],
          properties: {
            amount: { type: 'number', minimum: 0.001 },
            paymentSource: { type: 'string', enum: ['CASH', 'BANK', 'SPLIT'] },
            cashAmount: { type: 'number', minimum: 0 },
            bankAmount: { type: 'number', minimum: 0 },
            paymentDate: { type: 'string' },
            notes: { type: 'string' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = recordBillPaymentSchema.parse(request.body);

      const updated = await PurchasesService.recordPayment(companyId, userId, id, validated);
      return reply.send({ bill: updated });
    }
  );
};
