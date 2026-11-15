import { FastifyInstance, FastifyPluginAsync } from 'fastify';
import { MembersService } from './members.service.js';
import { inviteMemberSchema, acceptInviteSchema, updateMemberRolesSchema } from './members.schemas.js';
import { authenticate, requirePermissions } from '../rbac/rbac.guard.js';
import { createRateLimiter } from '../../core/security/security.middleware.js';

const acceptInviteRateLimiter = createRateLimiter({
  keyPrefix: 'members-accept-invite',
  maxRequests: 20,
  windowMs: 60_000,
});

export const membersRoutes: FastifyPluginAsync = async (app: FastifyInstance) => {
  // Invite employee / contractor
  app.post(
    '/invite',
    {
      preHandler: [authenticate, requirePermissions('company.members')],
      schema: {
        description: 'Invite a staff member or contractor with role and optional JIT expiry duration',
        tags: ['Employee Management'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['email', 'roleId'],
          properties: {
            email: { type: 'string', example: 'external.auditor@kpmg.bh' },
            roleId: { type: 'string', format: 'uuid' },
            validDays: { type: 'integer', example: 60, description: 'Optional JIT expiration duration in days' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const validated = inviteMemberSchema.parse(request.body);
      const result = await MembersService.inviteMember(companyId, validated);
      return reply.status(201).send(result);
    }
  );

  // Accept invitation (Public, rate-limited against token brute-force)
  app.post(
    '/accept-invite',
    {
      preHandler: [acceptInviteRateLimiter],
      schema: {
        description: 'Accept an invitation, set password, and join the company',
        tags: ['Employee Management'],
        body: {
          type: 'object',
          required: ['token', 'fullName', 'password'],
          properties: {
            token: { type: 'string', example: 'd41d8cd98f00b204e9800998ecf8427e...' },
            fullName: { type: 'string', example: 'Sarah Jenkins' },
            password: { type: 'string', example: 'StaffPassword2026!' },
            phone: { type: 'string', example: '+973 39887766' },
          },
        },
      },
    },
    async (request, reply) => {
      const validated = acceptInviteSchema.parse(request.body);
      const result = await MembersService.acceptInvite(validated);

      // Generate JWT for direct login after acceptance
      const token = app.jwt.sign(
        {
          userId: result.user.id,
          email: result.user.email,
          companyId: result.company.id,
        },
        { expiresIn: '7d' }
      );

      return reply.status(201).send({
        ...result,
        token,
      });
    }
  );

  // List company members
  app.get(
    '/',
    {
      preHandler: [authenticate, requirePermissions('company.view')],
      schema: {
        description: 'List all company employees, roles, and JIT access expiration dates',
        tags: ['Employee Management'],
        security: [{ bearerAuth: [] }],
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const members = await MembersService.listMembers(companyId);
      return reply.send({ members });
    }
  );

  // Update employee roles
  app.patch(
    '/:id/roles',
    {
      preHandler: [authenticate, requirePermissions('company.members')],
      schema: {
        description: 'Update the roles or JIT expiration for an employee',
        tags: ['Employee Management'],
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
      const validated = updateMemberRolesSchema.parse(request.body);
      const result = await MembersService.updateMemberRoles(companyId, id, validated);
      return reply.send(result);
    }
  );

  // Revoke member access
  app.delete(
    '/:id',
    {
      preHandler: [authenticate, requirePermissions('company.members')],
      schema: {
        description: 'Revoke and suspend employee access',
        tags: ['Employee Management'],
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
      const result = await MembersService.revokeMember(companyId, id);
      return reply.send(result);
    }
  );

  // Transfer company ownership
  app.post(
    '/transfer-ownership',
    {
      preHandler: [authenticate, requirePermissions('company.settings')],
      schema: {
        description: 'Transfer company ownership to another active member',
        tags: ['Employee Management'],
        security: [{ bearerAuth: [] }],
        body: {
          type: 'object',
          required: ['newOwnerUserId'],
          properties: {
            newOwnerUserId: { type: 'string', format: 'uuid' },
          },
        },
      },
    },
    async (request, reply) => {
      const companyId = request.tenantContext!.companyId;
      const currentUserId = request.tenantContext!.userId;
      const { newOwnerUserId } = request.body as { newOwnerUserId: string };
      const result = await MembersService.transferOwnership(companyId, currentUserId, newOwnerUserId);
      return reply.send(result);
    }
  );
};
