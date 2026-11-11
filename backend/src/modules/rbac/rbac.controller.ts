import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { RbacService } from './rbac.service.js';
import { createRoleSchema, updateRoleSchema } from './rbac.schemas.js';
import { authenticate, requirePermissions } from './rbac.guard.js';

export const rbacRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // List system permissions catalog
  app.get(
    '/permissions',
    {
      preHandler: [authenticate],
      schema: {
        description: 'Get all discrete system permissions grouped by domain category',
        tags: ['Roles & Permissions'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (_request, reply) => {
      const result = await RbacService.listPermissions();
      return reply.send(result);
    }
  );

  // List company roles
  app.get(
    '/roles',
    {
      preHandler: [authenticate],
      schema: {
        description: 'List all custom and system roles for the active company',
        tags: ['Roles & Permissions'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const roles = await RbacService.listRoles(companyId);
      return reply.send({ roles });
    }
  );

  // Create role
  app.post(
    '/roles',
    {
      preHandler: [authenticate, requirePermissions('company.roles')],
      schema: {
        description: 'Create a new custom role with specific permissions and ranking',
        tags: ['Roles & Permissions'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['name'],
          properties: {
            name: { type: 'string', example: 'Senior Supervisor' },
            description: { type: 'string', example: 'Supervises store staff and handles voided sales' },
            colorHex: { type: 'integer', example: 16753920 }, // Orange
            priority: { type: 'integer', example: 45 },
            permissionKeys: {
              type: 'array',
              items: { type: 'string' },
              example: ['sales.view', 'sales.create', 'sales.cancel', 'inventory.view'],
            },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = createRoleSchema.parse(request.body);
      const role = await RbacService.createRole(companyId, validated);
      return reply.status(201).send({ role });
    }
  );

  // Update role
  app.patch(
    '/roles/:id',
    {
      preHandler: [authenticate, requirePermissions('company.roles')],
      schema: {
        description: 'Update role details, color, ranking, or permission set',
        tags: ['Roles & Permissions'],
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
      const validated = updateRoleSchema.parse(request.body);
      const role = await RbacService.updateRole(companyId, id, validated);
      return reply.send({ role });
    }
  );

  // Delete role
  app.delete(
    '/roles/:id',
    {
      preHandler: [authenticate, requirePermissions('company.roles')],
      schema: {
        description: 'Delete a custom role (system roles cannot be deleted)',
        tags: ['Roles & Permissions'],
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
      const result = await RbacService.deleteRole(companyId, id);
      return reply.send(result);
    }
  );
};
