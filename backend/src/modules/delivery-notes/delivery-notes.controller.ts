import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { clampPagination } from '../../core/security/security.middleware.js';
import { authenticate, requireAnyPermission, requirePermissions } from '../rbac/rbac.guard.js';
import { DeliveryNotesService } from './delivery-notes.service.js';
import {
  createDeliveryNoteSchema,
  listDeliveryNotesQuerySchema,
  updateDeliveryNoteStatusSchema,
} from './delivery-notes.schemas.js';

export const deliveryNotesRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Issue Delivery Note (non-posting, zero prices)
  app.post(
    '/delivery-notes',
    {
      preHandler: [authenticate, requireAnyPermission('invoicing.create', 'invoicing.edit')],
      schema: {
        description: 'Generate a non-posting Delivery Note (DN-*) with item specs and redacted financial prices',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createDeliveryNoteSchema.parse(request.body);
      const deliveryNote = await DeliveryNotesService.createDeliveryNote(companyId, userId, validated);
      return reply.status(201).send({ deliveryNote });
    }
  );

  // 2. List Delivery Notes
  app.get(
    '/delivery-notes',
    {
      preHandler: [authenticate, requirePermissions('invoicing.view')],
      schema: {
        description: 'List Delivery Notes filtered by customer, invoice, or dispatch status',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = listDeliveryNotesQuerySchema.parse(request.query || {});
      const bounded = clampPagination(query.limit, query.offset);
      const result = await DeliveryNotesService.listDeliveryNotes(companyId, {
        invoiceId: query.invoiceId,
        customerId: query.customerId,
        status: query.status,
        search: query.search,
        limit: bounded.limit,
        offset: bounded.offset,
      });
      return reply.send(result);
    }
  );

  // 3. Get Delivery Note by ID
  app.get(
    '/delivery-notes/:id',
    {
      preHandler: [authenticate, requirePermissions('invoicing.view')],
      schema: {
        description: 'Fetch a single Delivery Note packing slip with redacted pricing',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { id } = request.params as { id: string };
      const deliveryNote = await DeliveryNotesService.getDeliveryNoteById(companyId, id);
      return reply.send({ deliveryNote });
    }
  );

  // 4. Transition Dispatch Status
  app.patch(
    '/delivery-notes/:id/status',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Transition Delivery Note dispatch state (PENDING -> DISPATCHED -> DELIVERED / CANCELLED)',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const validated = updateDeliveryNoteStatusSchema.parse(request.body);
      const deliveryNote = await DeliveryNotesService.updateStatus(companyId, userId, id, validated);
      return reply.send({ deliveryNote });
    }
  );
};
