import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { clampPagination } from '../../core/security/security.middleware.js';
import { authenticate, requireAnyPermission, requirePermissions } from '../rbac/rbac.guard.js';
import { EstimatesService } from './estimates.service.js';
import {
  convertEstimateSchema,
  createEstimateSchema,
  listEstimatesQuerySchema,
  updateEstimateSchema,
  updateEstimateStatusSchema,
} from './estimates.schemas.js';

export const estimatesRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Create Estimate / Quotation (non-posting)
  app.post(
    '/estimates',
    {
      preHandler: [authenticate, requireAnyPermission('invoicing.create', 'invoicing.edit')],
      schema: {
        description: 'Create a non-posting Sales Estimate / Quotation with itemized specifications',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createEstimateSchema.parse(request.body);
      const estimate = await EstimatesService.createEstimate(companyId, userId, validated);
      return reply.status(201).send({ estimate });
    }
  );

  // 2. List Estimates
  app.get(
    '/estimates',
    {
      preHandler: [authenticate, requirePermissions('invoicing.view')],
      schema: {
        description: 'List Estimates / Quotations filtered by customer, status, or search term',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = listEstimatesQuerySchema.parse(request.query || {});
      const bounded = clampPagination(query.limit, query.offset);
      const result = await EstimatesService.listEstimates(companyId, {
        customerId: query.customerId,
        status: query.status,
        search: query.search,
        limit: bounded.limit,
        offset: bounded.offset,
      });
      return reply.send(result);
    }
  );

  // 3. Get Estimate by ID
  app.get(
    '/estimates/:id',
    {
      preHandler: [authenticate, requirePermissions('invoicing.view')],
      schema: {
        description: 'Fetch a single Estimate / Quotation by ID',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { id } = request.params as { id: string };
      const estimate = await EstimatesService.getEstimateById(companyId, id);
      return reply.send({ estimate });
    }
  );

  // 4. Edit non-converted Estimate
  app.patch(
    '/estimates/:id',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Update line items, expiry, notes, or template family on a non-converted Estimate',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const validated = updateEstimateSchema.parse(request.body);
      const estimate = await EstimatesService.updateEstimate(companyId, userId, id, validated);
      return reply.send({ estimate });
    }
  );

  // 5. Transition Estimate Status (DRAFT -> SENT -> ACCEPTED / DECLINED / EXPIRED)
  app.patch(
    '/estimates/:id/status',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Update non-converted Estimate workflow status',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const validated = updateEstimateStatusSchema.parse(request.body);
      const estimate = await EstimatesService.updateStatus(companyId, userId, id, validated);
      return reply.send({ estimate });
    }
  );

  // 6. 1-Click Convert Estimate -> Tax Invoice
  app.post(
    '/estimates/:id/convert',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Atomically convert an Estimate into a GL-posted Tax Invoice',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const { id } = request.params as { id: string };
      const validated = convertEstimateSchema.parse(request.body || {});
      const result = await EstimatesService.convertToInvoice(companyId, userId, id, validated);
      return reply.status(201).send(result);
    }
  );
};
