import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { PartyLedgerType } from '@prisma/client';
import { authenticate, requireAnyPermission } from '../rbac/rbac.guard.js';
import { PartiesService } from './parties.service.js';
import {
  checkDuplicatePartySchema,
  createPartySchema,
  linkPartyRoleSchema,
  updatePartySchema,
} from './parties.schemas.js';

export const partiesRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // 1. Check Duplicate Party (CR, VAT, Phone, Email, Fuzzy Name)
  app.post(
    '/parties/check-duplicates',
    {
      preHandler: [
        authenticate,
        requireAnyPermission('sales.create', 'invoicing.create', 'purchases.create', 'inventory.suppliers'),
      ],
      schema: {
        description: 'Detect existing Party records matching entered CR/VAT/phone/email/name before creation',
        tags: ['Parties & Sub-Ledgers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = checkDuplicatePartySchema.parse(request.body || {});
      const result = await PartiesService.findPotentialDuplicates(companyId, validated);
      return reply.send(result);
    }
  );

  // 2. List Parties filtered by role (CUSTOMER | SUPPLIER | ALL)
  app.get(
    '/parties',
    {
      preHandler: [
        authenticate,
        requireAnyPermission('sales.view', 'invoicing.view', 'purchases.view', 'accounting.accounts.view'),
      ],
      schema: {
        description: 'List shared Party records with independent Receivable and Payable ledger balances',
        tags: ['Parties & Sub-Ledgers'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            role: { type: 'string', enum: ['ALL', 'CUSTOMER', 'SUPPLIER'], default: 'ALL' },
            search: { type: 'string' },
            includeInactive: { type: 'boolean', default: false },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const query = request.query as {
        role?: 'ALL' | 'CUSTOMER' | 'SUPPLIER';
        search?: string;
        includeInactive?: boolean;
      };
      const result = await PartiesService.listParties(companyId, query);
      return reply.send(result);
    }
  );

  // 3. Get Single Party Details
  app.get(
    '/parties/:id',
    {
      preHandler: [
        authenticate,
        requireAnyPermission('sales.view', 'invoicing.view', 'purchases.view', 'accounting.accounts.view'),
      ],
      schema: {
        description: 'Get Party identity, profiles, customer/supplier sub-ledgers, and open documents',
        tags: ['Parties & Sub-Ledgers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const result = await PartiesService.getPartyById(companyId, id);
      return reply.send(result);
    }
  );

  // 4. Create Shared Party + Profiles + Sub-Ledgers
  app.post(
    '/parties',
    {
      preHandler: [
        authenticate,
        requireAnyPermission('sales.create', 'invoicing.create', 'purchases.create', 'inventory.suppliers'),
      ],
      schema: {
        description: 'Create a shared Party with Customer, Supplier, or dual relationship and automatic sub-ledgers',
        tags: ['Parties & Sub-Ledgers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = createPartySchema.parse(request.body);
      const result = await PartiesService.createParty(companyId, userId, validated);
      return reply.status(201).send(result);
    }
  );

  // 5. Update Party & Profile Settings
  app.patch(
    '/parties/:id',
    {
      preHandler: [
        authenticate,
        requireAnyPermission('sales.create', 'invoicing.edit', 'purchases.edit', 'inventory.suppliers'),
      ],
      schema: {
        description: 'Update shared Party metadata, customer/supplier profile settings, or archive state',
        tags: ['Parties & Sub-Ledgers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = updatePartySchema.parse(request.body || {});
      const result = await PartiesService.updateParty(companyId, userId, id, validated);
      return reply.send(result);
    }
  );

  // 6. Link Missing Relationship (Customer or Supplier) to Existing Party
  app.post(
    '/parties/:id/link-role',
    {
      preHandler: [
        authenticate,
        requireAnyPermission('sales.create', 'invoicing.create', 'purchases.create', 'inventory.suppliers'),
      ],
      schema: {
        description: 'Attach Customer or Supplier relationship + sub-ledger to an already-existing Party record',
        tags: ['Parties & Sub-Ledgers'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const userId = request.tenantContext!.userId;
      const validated = linkPartyRoleSchema.parse(request.body);
      const result = await PartiesService.linkRole(companyId, userId, id, validated);
      return reply.send(result);
    }
  );

  // 7. Party Statement of Account (strictly separated by CUSTOMER AR 1200 or SUPPLIER AP 2010)
  app.get(
    '/parties/:id/statement',
    {
      preHandler: [
        authenticate,
        requireAnyPermission('sales.view', 'invoicing.view', 'purchases.view', 'accounting.reports.view'),
      ],
      schema: {
        description: 'Get chronological ledger-derived Statement of Account for a Party Customer or Supplier sub-ledger',
        tags: ['Parties & Sub-Ledgers'],
        security: [{ bearerAuth: [] }],
        querystring: {
          type: 'object',
          properties: {
            ledgerType: { type: 'string', enum: ['CUSTOMER', 'SUPPLIER'], default: 'CUSTOMER' },
            startDate: { type: 'string' },
            endDate: { type: 'string' },
          },
        },
      },
    },
    async (request, reply) => {
      const { id } = request.params as { id: string };
      const companyId = request.tenantContext!.companyId;
      const query = request.query as {
        ledgerType?: PartyLedgerType;
        startDate?: string;
        endDate?: string;
      };
      const result = await PartiesService.getPartyStatement(companyId, id, {
        ledgerType: query.ledgerType === 'SUPPLIER' ? 'SUPPLIER' : 'CUSTOMER',
        startDate: query.startDate ? new Date(query.startDate) : undefined,
        endDate: query.endDate ? new Date(query.endDate) : undefined,
      });
      return reply.send(result);
    }
  );
};
