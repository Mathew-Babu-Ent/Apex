import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { InvoicingService } from './invoicing.service.js';
import {
  createInvoiceSchema,
  updateInvoiceStatusSchema,
  createCustomerSchema,
} from './invoicing.schemas.js';
import { authenticate, requirePermissions, requireAnyPermission } from '../rbac/rbac.guard.js';
import { clampPagination } from '../../core/security/security.middleware.js';

export const invoicingRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Create Tax Invoice
  app.post(
    '/invoices',
    {
      preHandler: [authenticate, requirePermissions('invoicing.create')],
      schema: {
        description: 'Create a Bahrain NBR-compliant tax invoice with automatic Accounts Receivable posting',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['customerId', 'dueDate', 'lines'],
          properties: {
            customerId: { type: 'string', format: 'uuid' },
            saleId: { type: 'string', format: 'uuid' },
            dueDate: { type: 'string', example: '2026-12-01' },
            notes: { type: 'string', example: 'Net 30 payment terms' },
            lines: {
              type: 'array',
              items: {
                type: 'object',
                required: ['description', 'quantity', 'unitPrice'],
                properties: {
                  productId: { type: 'string', format: 'uuid' },
                  description: { type: 'string', example: 'Consulting Services' },
                  quantity: { type: 'number', example: 10 },
                  unitPrice: { type: 'number', example: 50.0 },
                  taxRate: { type: 'number', default: 0.1, example: 0.1 },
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
      const validated = createInvoiceSchema.parse(request.body);
      const invoice = await InvoicingService.createInvoice(companyId, userId, validated);
      return reply.status(201).send({ invoice });
    }
  );

  // 2. List Invoices
  app.get(
    '/invoices',
    {
      preHandler: [authenticate, requirePermissions('invoicing.view')],
      schema: {
        description: 'List issued tax invoices with filtering and pagination',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            status: { type: 'string' },
            customerId: { type: 'string', format: 'uuid' },
            limit: { type: 'integer', default: 50 },
            offset: { type: 'integer', default: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { status, customerId, limit, offset } = request.query as {
        status?: string;
        customerId?: string;
        limit?: number;
        offset?: number;
      };
      const bounded = clampPagination(limit, offset);
      const result = await InvoicingService.listInvoices(
        companyId,
        status,
        customerId,
        bounded.limit,
        bounded.offset
      );
      return reply.send(result);
    }
  );

  // 3. Get Invoice Details
  app.get(
    '/invoices/:id',
    {
      preHandler: [authenticate, requirePermissions('invoicing.view')],
      schema: {
        description: 'Get tax invoice breakdown with customer CR, VAT number, and balance due',
        tags: ['Invoicing & Customers'],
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
      const invoice = await InvoicingService.getInvoiceById(companyId, id);
      return reply.send({ invoice });
    }
  );

  // 4. Update Invoice Status / Record Payment
  app.patch(
    '/invoices/:id/status',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Update invoice status and record payment received',
        tags: ['Invoicing & Customers'],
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
          required: ['status'],
          properties: {
            status: { type: 'string', enum: ['DRAFT', 'ISSUED', 'PARTIALLY_PAID', 'PAID', 'OVERDUE', 'CANCELLED'] },
            amountPaid: { type: 'number', example: 100.0 },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const validated = updateInvoiceStatusSchema.parse(request.body);
      const invoice = await InvoicingService.updateInvoiceStatus(companyId, id, validated);
      return reply.send({ invoice });
    }
  );

  // 5. Create Customer
  app.post(
    '/customers',
    {
      preHandler: [authenticate, requireAnyPermission('sales.create', 'invoicing.create')],
      schema: {
        description: 'Create a B2B or retail customer record with CR and VAT numbers',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['name'],
          properties: {
            name: { type: 'string', example: 'Al-Hilal Trading Co.' },
            email: { type: 'string', format: 'email', example: 'accounts@alhilal.bh' },
            phone: { type: 'string', example: '+973 17112233' },
            crNumber: { type: 'string', example: '99881-2' },
            vatNumber: { type: 'string', example: '200088776600002' },
            address: { type: 'string', example: 'Seef District, Building 100, Manama, Bahrain' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = createCustomerSchema.parse(request.body);
      const customer = await InvoicingService.createCustomer(companyId, validated);
      return reply.status(201).send({ customer });
    }
  );

  // 6. List Customers
  app.get(
    '/customers',
    {
      preHandler: [authenticate, requireAnyPermission('sales.view', 'invoicing.view')],
      schema: {
        description: 'List and search customers by name, phone, email, or CR number',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            search: { type: 'string' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { search } = request.query as { search?: string };
      const customers = await InvoicingService.listCustomers(companyId, search);
      return reply.send({ customers });
    }
  );
};
