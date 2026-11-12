import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { ExpensesService } from './expenses.service.js';
import {
  createExpenseSchema,
  createExpenseCategorySchema,
  createRecurringExpenseSchema,
  updateExpenseSchema,
  updateRecurringExpenseSchema,
} from './expenses.schemas.js';
import { authenticate, requirePermissions } from '../rbac/rbac.guard.js';
import { clampPagination } from '../../core/security/security.middleware.js';

export const expensesRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. List Expenses
  app.get(
    '/expenses',
    {
      preHandler: [authenticate, requirePermissions('expenses.view')],
      schema: {
        description: 'List operational expenses with category and settlement breakdown',
        tags: ['Expenses & Operations'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            categoryId: { type: 'string', format: 'uuid' },
            supplierId: { type: 'string', format: 'uuid' },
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
        categoryId?: string;
        supplierId?: string;
        startDate?: string;
        endDate?: string;
        limit?: number;
        offset?: number;
      };

      const bounded = clampPagination(query.limit, query.offset);
      const result = await ExpensesService.listExpenses(companyId, {
        categoryId: query.categoryId,
        supplierId: query.supplierId,
        startDate: query.startDate ? new Date(query.startDate) : undefined,
        endDate: query.endDate ? new Date(query.endDate) : undefined,
        limit: bounded.limit,
        offset: bounded.offset,
      });

      return reply.send(result);
    }
  );

  // 2. Record Direct Expense
  app.post(
    '/expenses',
    {
      preHandler: [authenticate, requirePermissions('expenses.create')],
      schema: {
        description: 'Record an operational expense (Cash or Bank) and automatically post to General Ledger',
        tags: ['Expenses & Operations'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['categoryId', 'description', 'amount', 'paymentMethod'],
          properties: {
            categoryId: { type: 'string', format: 'uuid' },
            description: { type: 'string', example: 'Office high-speed fiber internet subscription' },
            amount: { type: 'number', example: 35.0 },
            taxAmount: { type: 'number', example: 3.5 },
            paymentMethod: { type: 'string', enum: ['CASH', 'BANK_TRANSFER', 'PETTY_CASH'] },
            expenseDate: { type: 'string', format: 'date-time' },
            supplierId: { type: 'string', format: 'uuid' },
            receiptUrl: { type: 'string', format: 'uri' },
            receiptFileName: { type: 'string' },
            receiptFileData: { type: 'string' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createExpenseSchema.parse(request.body);

      const expense = await ExpensesService.createExpense(companyId, userId, validated);
      return reply.status(201).send({ expense });
    }
  );

  // 2b. Get Expense Receipt Attachment (Lazy Load)
  app.get(
    '/expenses/:id/receipt',
    {
      preHandler: [authenticate, requirePermissions('expenses.view')],
      schema: {
        description: 'Fetch attached image/PDF receipt payload for an expense',
        tags: ['Expenses & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const receipt = await ExpensesService.getExpenseReceipt(companyId, id);
      return reply.send({ receipt });
    }
  );

  // 2c. Edit Expense (Synchronizes linked JournalEntry)
  app.patch(
    '/expenses/:id',
    {
      preHandler: [authenticate, requirePermissions('expenses.create')],
      schema: {
        description: 'Update an expense and synchronize its linked general ledger entry',
        tags: ['Expenses & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = updateExpenseSchema.parse(request.body);
      const expense = await ExpensesService.editExpense(companyId, userId, id, validated);
      return reply.send({ expense });
    }
  );

  // 2d. Delete Expense (Posts compensating REVERSAL JournalEntry)
  app.delete(
    '/expenses/:id',
    {
      preHandler: [authenticate, requirePermissions('expenses.create')],
      schema: {
        description: 'Delete an expense with IFRS compensating ledger reversal',
        tags: ['Expenses & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const result = await ExpensesService.deleteExpense(companyId, userId, id);
      return reply.send(result);
    }
  );

  // 3. List Expense Categories
  app.get(
    '/expenses/categories',
    {
      preHandler: [authenticate, requirePermissions('expenses.view')],
      schema: {
        description: 'List expense categories with linked default ledger accounts',
        tags: ['Expenses & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const categories = await ExpensesService.listCategories(companyId);
      return reply.send({ categories });
    }
  );

  // 4. Create Expense Category
  app.post(
    '/expenses/categories',
    {
      preHandler: [authenticate, requirePermissions('expenses.create')],
      schema: {
        description: 'Create a new expense category',
        tags: ['Expenses & Operations'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['name'],
          properties: {
            name: { type: 'string', example: 'Marketing & Influencer Collabs' },
            defaultAccountId: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = createExpenseCategorySchema.parse(request.body);
      const category = await ExpensesService.createCategory(companyId, validated);
      return reply.status(201).send({ category });
    }
  );

  // 5. List Recurring Expenses
  app.get(
    '/expenses/recurring',
    {
      preHandler: [authenticate, requirePermissions('expenses.view')],
      schema: {
        description: 'List recurring expense schedules (Rent, Utilities, Software subscriptions)',
        tags: ['Expenses & Operations'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            status: { type: 'string', enum: ['ACTIVE', 'PAUSED', 'CANCELLED'] },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const { status } = request.query as { status?: any };
      const recurring = await ExpensesService.listRecurringExpenses(companyId, status);
      return reply.send({ count: recurring.length, recurring });
    }
  );

  // 6. Create Recurring Expense
  app.post(
    '/expenses/recurring',
    {
      preHandler: [authenticate, requirePermissions('expenses.recurring_manage')],
      schema: {
        description: 'Schedule a recurring expense with frequency and next due date',
        tags: ['Expenses & Operations'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['title', 'categoryId', 'description', 'amount', 'nextExpenseDate'],
          properties: {
            title: { type: 'string', example: 'Monthly Shop Rent' },
            categoryId: { type: 'string', format: 'uuid' },
            description: { type: 'string', example: 'Seef Mall Commercial Lease' },
            amount: { type: 'number', example: 450.0 },
            taxRate: { type: 'number', default: 0.10 },
            paymentSource: { type: 'string', enum: ['CASH', 'BANK'], default: 'BANK' },
            frequency: { type: 'string', enum: ['DAILY', 'WEEKLY', 'MONTHLY', 'QUARTERLY', 'YEARLY'], default: 'MONTHLY' },
            nextExpenseDate: { type: 'string', format: 'date-time' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = createRecurringExpenseSchema.parse(request.body);
      const recurring = await ExpensesService.createRecurringExpense(companyId, validated);
      return reply.status(201).send({ recurring });
    }
  );

  // 7. Update / Pause Recurring Expense
  app.patch(
    '/expenses/recurring/:id',
    {
      preHandler: [authenticate, requirePermissions('expenses.recurring_manage')],
      schema: {
        description: 'Update recurring expense parameters or toggle ACTIVE/PAUSED status',
        tags: ['Expenses & Operations'],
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
          properties: {
            title: { type: 'string' },
            description: { type: 'string' },
            amount: { type: 'number' },
            paymentSource: { type: 'string', enum: ['CASH', 'BANK'] },
            frequency: { type: 'string', enum: ['DAILY', 'WEEKLY', 'MONTHLY', 'QUARTERLY', 'YEARLY'] },
            nextExpenseDate: { type: 'string', format: 'date-time' },
            status: { type: 'string', enum: ['ACTIVE', 'PAUSED', 'CANCELLED'] },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const validated = updateRecurringExpenseSchema.parse(request.body);

      const updated = await ExpensesService.updateRecurringExpense(companyId, id, validated);
      return reply.send({ recurring: updated });
    }
  );

  // 8. Process Due Recurring Expenses (Auto-Log)
  app.post(
    '/expenses/recurring/process-due',
    {
      preHandler: [authenticate, requirePermissions('expenses.recurring_manage')],
      schema: {
        description: 'Trigger automated processing of recurring expenses that have reached their due date',
        tags: ['Expenses & Operations'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const result = await ExpensesService.processDueRecurringExpenses(companyId, userId);
      return reply.send(result);
    }
  );
};
