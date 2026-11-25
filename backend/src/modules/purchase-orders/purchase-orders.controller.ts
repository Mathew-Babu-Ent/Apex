import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { clampPagination } from '../../core/security/security.middleware.js';
import { authenticate, requireAnyPermission, requirePermissions } from '../rbac/rbac.guard.js';
import { PurchaseOrdersService } from './purchase-orders.service.js';
import {
  convertPurchaseOrderSchema,
  createPurchaseOrderSchema,
  listPurchaseOrdersQuerySchema,
  updatePurchaseOrderSchema,
  updatePurchaseOrderStatusSchema,
} from './purchase-orders.schemas.js';

export const purchaseOrdersRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Create Purchase Order (non-posting)
  app.post(
    '/purchase-orders',
    {
      preHandler: [authenticate, requireAnyPermission('purchases.create', 'purchases.edit')],
      schema: {
        description: 'Create a non-posting Purchase Order with expected delivery date & itemized specs',
        tags: ['Purchases & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createPurchaseOrderSchema.parse(request.body);
      const purchaseOrder = await PurchaseOrdersService.createPurchaseOrder(companyId, userId, validated);
      return reply.status(201).send({ purchaseOrder });
    }
  );

  // 2. List Purchase Orders
  app.get(
    '/purchase-orders',
    {
      preHandler: [authenticate, requirePermissions('purchases.view')],
      schema: {
        description: 'List Purchase Orders filtered by supplier, status, or search term',
        tags: ['Purchases & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = listPurchaseOrdersQuerySchema.parse(request.query || {});
      const bounded = clampPagination(query.limit, query.offset);
      const result = await PurchaseOrdersService.listPurchaseOrders(companyId, {
        supplierId: query.supplierId,
        status: query.status,
        search: query.search,
        limit: bounded.limit,
        offset: bounded.offset,
      });
      return reply.send(result);
    }
  );

  // 3. Get Purchase Order by ID
  app.get(
    '/purchase-orders/:id',
    {
      preHandler: [authenticate, requirePermissions('purchases.view')],
      schema: {
        description: 'Fetch a single Purchase Order by ID',
        tags: ['Purchases & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { id } = request.params as { id: string };
      const purchaseOrder = await PurchaseOrdersService.getPurchaseOrderById(companyId, id);
      return reply.send({ purchaseOrder });
    }
  );

  // 4. Edit non-billed Purchase Order
  app.patch(
    '/purchase-orders/:id',
    {
      preHandler: [authenticate, requirePermissions('purchases.edit')],
      schema: {
        description: 'Update supplier, items, or expected delivery date on an open Purchase Order',
        tags: ['Purchases & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const validated = updatePurchaseOrderSchema.parse(request.body);
      const purchaseOrder = await PurchaseOrdersService.updatePurchaseOrder(
        companyId,
        userId,
        id,
        validated
      );
      return reply.send({ purchaseOrder });
    }
  );

  // 5. Update Purchase Order Status
  app.patch(
    '/purchase-orders/:id/status',
    {
      preHandler: [authenticate, requirePermissions('purchases.edit')],
      schema: {
        description: 'Transition Purchase Order status cleanly while preventing edits to billed POs',
        tags: ['Purchases & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const validated = updatePurchaseOrderStatusSchema.parse(request.body);
      const purchaseOrder = await PurchaseOrdersService.updateStatus(companyId, userId, id, validated);
      return reply.send({ purchaseOrder });
    }
  );

  // 6. 1-Click Convert Purchase Order -> Purchase Bill (+ optional Stock Receipt)
  app.post(
    '/purchase-orders/:id/convert',
    {
      preHandler: [authenticate, requirePermissions('purchases.edit')],
      schema: {
        description: 'Atomically convert a Purchase Order into a GL-posted Purchase Bill and update inventory',
        tags: ['Purchases & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const validated = convertPurchaseOrderSchema.parse(request.body || {});
      const result = await PurchaseOrdersService.convertToBill(companyId, userId, id, validated);
      return reply.status(201).send(result);
    }
  );
};
