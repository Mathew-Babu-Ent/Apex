import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { CreditNotesService } from './credit-notes.service.js';
import {
  applyCreditNoteSchema,
  createCreditNoteSchema,
  listCreditNotesQuerySchema,
  refundCreditNoteSchema,
  voidCreditNoteSchema,
} from './credit-notes.schemas.js';
import { authenticate, requirePermissions } from '../rbac/rbac.guard.js';
import { clampPagination } from '../../core/security/security.middleware.js';

export const creditNotesRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Issue Tax Credit Note
  app.post(
    '/credit-notes',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Issue a Bahrain NBR-compliant Tax Credit Note reversing revenue, VAT, AR, and optionally restocking stock',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createCreditNoteSchema.parse(request.body);
      const creditNote = await CreditNotesService.createCreditNote(companyId, userId, validated);
      return reply.status(201).send({ creditNote });
    }
  );

  // 2. List Credit Notes
  app.get(
    '/credit-notes',
    {
      preHandler: [authenticate, requirePermissions('invoicing.view')],
      schema: {
        description: 'List issued Tax Credit Notes filtered by customer, invoice, or status',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = listCreditNotesQuerySchema.parse(request.query || {});
      const bounded = clampPagination(query.limit, query.offset);
      const result = await CreditNotesService.listCreditNotes(companyId, {
        customerId: query.customerId,
        invoiceId: query.invoiceId,
        status: query.status,
        limit: bounded.limit,
        offset: bounded.offset,
      });
      return reply.send(result);
    }
  );

  // 3. Get Credit Note Details
  app.get(
    '/credit-notes/:id',
    {
      preHandler: [authenticate, requirePermissions('invoicing.view')],
      schema: {
        description: 'Get single Tax Credit Note with line items and General Ledger journal entry',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: { id: { type: 'string', format: 'uuid' } },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const creditNote = await CreditNotesService.getCreditNoteById(companyId, id);
      return reply.send({ creditNote });
    }
  );

  // 4. Apply Credit Note to Open Invoice
  app.post(
    '/credit-notes/:id/apply',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Apply an unapplied Credit Note balance against an unpaid customer invoice',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: { id: { type: 'string', format: 'uuid' } },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = applyCreditNoteSchema.parse(request.body);
      const creditNote = await CreditNotesService.applyToInvoice(companyId, userId, id, validated);
      return reply.send({ creditNote });
    }
  );

  // 5. Refund Remaining Credit Note via Cash or Bank
  app.post(
    '/credit-notes/:id/refund',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Refund unapplied Credit Note balance to customer via Cash or Bank',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: { id: { type: 'string', format: 'uuid' } },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = refundCreditNoteSchema.parse(request.body);
      const creditNote = await CreditNotesService.refundCreditNote(companyId, userId, id, validated);
      return reply.send({ creditNote });
    }
  );

  // 6. Void Unapplied Credit Note
  app.post(
    '/credit-notes/:id/void',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Void an unapplied Credit Note with balanced reversing journal entries',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: { id: { type: 'string', format: 'uuid' } },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = voidCreditNoteSchema.parse(request.body || {});
      const creditNote = await CreditNotesService.voidCreditNote(companyId, userId, id, validated);
      return reply.send({ creditNote });
    }
  );
};
