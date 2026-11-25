import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { VendorCreditsService } from './vendor-credits.service.js';
import {
  applyVendorCreditSchema,
  createVendorCreditSchema,
  listVendorCreditsQuerySchema,
  refundVendorCreditSchema,
  voidVendorCreditSchema,
} from './vendor-credits.schemas.js';
import { authenticate, requireAnyPermission, requirePermissions } from '../rbac/rbac.guard.js';
import { clampPagination } from '../../core/security/security.middleware.js';

export const vendorCreditsRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Create Vendor Credit
  app.post(
    '/vendor-credits',
    {
      preHandler: [authenticate, requireAnyPermission('purchases.create', 'purchases.edit')],
      schema: {
        description: 'Record a Supplier Vendor Credit reducing Accounts Payable, Input VAT, and purchase expense or inventory',
        tags: ['Purchases & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createVendorCreditSchema.parse(request.body);
      const vendorCredit = await VendorCreditsService.createVendorCredit(companyId, userId, validated);
      return reply.status(201).send({ vendorCredit });
    }
  );

  // 2. List Vendor Credits
  app.get(
    '/vendor-credits',
    {
      preHandler: [authenticate, requirePermissions('purchases.view')],
      schema: {
        description: 'List supplier vendor credits filtered by supplier, bill, or status',
        tags: ['Purchases & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = listVendorCreditsQuerySchema.parse(request.query || {});
      const bounded = clampPagination(query.limit, query.offset);
      const result = await VendorCreditsService.listVendorCredits(companyId, {
        supplierId: query.supplierId,
        billId: query.billId,
        status: query.status,
        limit: bounded.limit,
        offset: bounded.offset,
      });
      return reply.send(result);
    }
  );

  // 3. Get Single Vendor Credit
  app.get(
    '/vendor-credits/:id',
    {
      preHandler: [authenticate, requirePermissions('purchases.view')],
      schema: {
        description: 'Get details of a supplier vendor credit with lines and journal entry',
        tags: ['Purchases & Operations'],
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
      const vendorCredit = await VendorCreditsService.getVendorCreditById(companyId, id);
      return reply.send({ vendorCredit });
    }
  );

  // 4. Apply Vendor Credit against Open Purchase Bill
  app.post(
    '/vendor-credits/:id/apply',
    {
      preHandler: [authenticate, requirePermissions('purchases.edit')],
      schema: {
        description: 'Apply an open Vendor Credit balance against an unpaid supplier bill',
        tags: ['Purchases & Operations'],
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
      const validated = applyVendorCreditSchema.parse(request.body);
      const vendorCredit = await VendorCreditsService.applyToBill(companyId, userId, id, validated);
      return reply.send({ vendorCredit });
    }
  );

  // 5. Record Cash/Bank Refund Received from Supplier
  app.post(
    '/vendor-credits/:id/refund',
    {
      preHandler: [authenticate, requireAnyPermission('purchases.pay', 'purchases.edit')],
      schema: {
        description: 'Record Cash/Bank refund received from supplier settling an open Vendor Credit',
        tags: ['Purchases & Operations'],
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
      const validated = refundVendorCreditSchema.parse(request.body);
      const vendorCredit = await VendorCreditsService.refundVendorCredit(companyId, userId, id, validated);
      return reply.send({ vendorCredit });
    }
  );

  // 6. Void Unapplied Vendor Credit
  app.post(
    '/vendor-credits/:id/void',
    {
      preHandler: [authenticate, requirePermissions('purchases.edit')],
      schema: {
        description: 'Void an unapplied Vendor Credit with balanced reversing journal entries',
        tags: ['Purchases & Operations'],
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
      const validated = voidVendorCreditSchema.parse(request.body || {});
      const vendorCredit = await VendorCreditsService.voidVendorCredit(companyId, userId, id, validated);
      return reply.send({ vendorCredit });
    }
  );
};
