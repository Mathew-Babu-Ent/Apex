import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { InvoicingService } from './invoicing.service.js';
import {
  cancelInvoiceSchema,
  createInvoiceSchema,
  customerTabTransactionSchema,
  createCustomerSchema,
  revertInvoicePaymentSchema,
  updateCustomerSchema,
  updateInvoiceSchema,
  updateInvoiceStatusSchema,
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

  // 2. List Unified Invoices (Sales, Purchases, Expenses)
  app.get(
    '/invoices',
    {
      preHandler: [authenticate, requirePermissions('invoicing.view')],
      schema: {
        description: 'List unified invoices across Sales (POS + B2B), Purchases, and Expenses',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            status: { type: 'string' },
            type: { type: 'string', enum: ['ALL', 'SALES', 'PURCHASES', 'EXPENSES'] },
            customerId: { type: 'string', format: 'uuid' },
            limit: { type: 'integer', default: 50 },
            offset: { type: 'integer', default: 0 },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { status, type, customerId, limit, offset } = request.query as {
        status?: string;
        type?: 'ALL' | 'SALES' | 'PURCHASES' | 'EXPENSES';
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
        bounded.offset,
        type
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

  // 4. Update Invoice Status / Record Payment (Updates AR & Cash/Bank Accounts)
  app.patch(
    '/invoices/:id/status',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Update invoice status and record payment received into Cash/Bank & AR ledger',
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
      const userId = request.tenantContext!.userId;
      const validated = updateInvoiceStatusSchema.parse(request.body);
      const invoice = await InvoicingService.updateInvoiceStatus(companyId, userId, id, validated);
      return reply.send({ invoice });
    }
  );

  // 4b. Edit Invoice (Header, Lines, Due Date, Notes)
  app.put(
    '/invoices/:id',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Edit invoice line items, customer, due date, and notes with automated ledger balancing',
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
      const userId = request.tenantContext!.userId;
      const validated = updateInvoiceSchema.parse(request.body);
      const invoice = await InvoicingService.updateInvoice(companyId, userId, id, validated);
      return reply.send({ invoice });
    }
  );

  // 4c. Cancel Invoice (Zero Numbering Gap, Reversing Journals & Inventory Restoration)
  app.post(
    '/invoices/:id/cancel',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Cancel invoice, post balancing reversal journal entries, and restore inventory quantities',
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
      const userId = request.tenantContext!.userId;
      const validated = cancelInvoiceSchema.parse(request.body || {});
      const result = await InvoicingService.cancelInvoice(companyId, userId, id, validated);
      return reply.send({ invoice: result });
    }
  );

  // 4d. Revert Paid / Partially Paid Invoice Back to Unpaid (Reverses Payment Journals)
  app.post(
    '/invoices/:id/revert-payment',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Revert recorded payments on an invoice back to unpaid status with balanced Cash/Bank reversal journals',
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
      const userId = request.tenantContext!.userId;
      const validated = revertInvoicePaymentSchema.parse(request.body || {});
      const result = await InvoicingService.revertInvoicePayment(companyId, userId, id, validated.reason);
      return reply.send({ invoice: result });
    }
  );

  // 4e. Quick Set Due Date (resolves NO_DUE_DATE flags from Receivables Aging)
  app.patch(
    '/invoices/:id/due-date',
    {
      preHandler: [authenticate, requirePermissions('invoicing.edit')],
      schema: {
        description: 'Set or update an invoice due date without modifying line items or ledger entries',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const body = (request.body || {}) as { dueDate?: string; paymentTerms?: string };
      if (!body.dueDate || isNaN(Date.parse(body.dueDate))) {
        return reply.status(400).send({ status: 400, message: 'Valid ISO dueDate is required.' });
      }
      const invoice = await InvoicingService.setInvoiceDueDate(
        companyId,
        userId,
        id,
        new Date(body.dueDate),
        body.paymentTerms
      );
      return reply.send({ invoice });
    }
  );

  // 5. Create Customer
  app.post(
    '/customers',
    {
      preHandler: [authenticate, requireAnyPermission('sales.create', 'invoicing.create')],
      schema: {
        description: 'Create a customer record (Customer, Corporate, or Tab account)',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = createCustomerSchema.parse(request.body);
      const customer = await InvoicingService.createCustomer(companyId, validated);
      return reply.status(201).send({ customer });
    }
  );

  // 6. List Customers (with live Receivables & Payables balances and Category filter)
  app.get(
    '/customers',
    {
      preHandler: [authenticate, requireAnyPermission('sales.view', 'invoicing.view')],
      schema: {
        description: 'List customers by category with live receivables and payables balances',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            search: { type: 'string' },
            category: { type: 'string', enum: ['CUSTOMER', 'CORPORATE', 'TAB'] },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { search, category } = request.query as { search?: string; category?: string };
      const customers = await InvoicingService.listCustomers(companyId, search, category);
      return reply.send({ customers });
    }
  );

  // 7. Get Customer Ledger Details (Popup Data)
  app.get(
    '/customers/:id',
    {
      preHandler: [authenticate, requireAnyPermission('sales.view', 'invoicing.view')],
      schema: {
        description: 'Get itemized receivables, payables, invoices, and tab activity for a customer',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const details = await InvoicingService.getCustomerDetails(companyId, id);
      return reply.send(details);
    }
  );

  // 8. Update / Archive Customer
  app.patch(
    '/customers/:id',
    {
      preHandler: [authenticate, requireAnyPermission('sales.create', 'invoicing.edit')],
      schema: {
        description: 'Update customer details, category, or archive status',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const validated = updateCustomerSchema.parse(request.body);
      const customer = await InvoicingService.updateCustomer(companyId, id, validated);
      return reply.send({ customer });
    }
  );

  // 9. Customer Tab / Receivable / Payable Action (Atomic Ledger Posting)
  app.post(
    '/customers/:id/tab-transactions',
    {
      preHandler: [authenticate, requireAnyPermission('sales.create', 'invoicing.create')],
      schema: {
        description: 'Charge tab, collect tab payment, record customer payable credit, or settle payable',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = customerTabTransactionSchema.parse(request.body);
      const result = await InvoicingService.recordCustomerTabTransaction(
        companyId,
        userId,
        id,
        validated
      );
      return reply.status(201).send(result);
    }
  );

  // 10. Customer Statement of Accounts (SOA)
  app.get(
    '/customers/:id/statement',
    {
      preHandler: [authenticate, requireAnyPermission('sales.view', 'invoicing.view')],
      schema: {
        description: 'Get Statement of Accounts (SOA) with opening balance, chronological debits/credits, and running balance',
        tags: ['Invoicing & Customers'],
        security: [{ bearerAuth: [] }],
        params: {
          type: 'object',
          required: ['id'],
          properties: {
            id: { type: 'string', format: 'uuid' },
          },
        },
        querystring: {
          type: 'object',
          properties: {
            startDate: { type: 'string' },
            endDate: { type: 'string' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const { startDate, endDate } = request.query as { startDate?: string; endDate?: string };
      const statement = await InvoicingService.getCustomerStatement(companyId, id, startDate, endDate);
      return reply.send(statement);
    }
  );
};
