import { rawPrisma } from '../../core/database/prisma.client.js';
import { SYSTEM_PERMISSIONS } from '../../core/constants/bahrain-accounts.constant.js';
import { BadRequestError, ForbiddenError, NotFoundError } from '../../core/errors/app.error.js';
import { CreateRoleInput, UpdateRoleInput } from './rbac.schemas.js';

export class RbacService {
  /**
   * List all system permissions, auto-seeding default permissions if empty.
   */
  static async listPermissions() {
    let permissions = await rawPrisma.permission.findMany({
      orderBy: [{ category: 'asc' }, { label: 'asc' }],
    });

    if (permissions.length < SYSTEM_PERMISSIONS.length) {
      await rawPrisma.permission.createMany({
        data: [...SYSTEM_PERMISSIONS],
        skipDuplicates: true,
      });
      permissions = await rawPrisma.permission.findMany({
        orderBy: [{ category: 'asc' }, { label: 'asc' }],
      });
    }

    // Group permissions by category for clean UI consumption
    const grouped = permissions.reduce((acc, perm) => {
      if (!acc[perm.category]) {
        acc[perm.category] = [];
      }
      acc[perm.category].push({
        id: perm.id,
        key: perm.key,
        label: perm.label,
        description: perm.description,
      });
      return acc;
    }, {} as Record<string, Array<{ id: string; key: string; label: string; description: string | null }>>);

    return {
      total: permissions.length,
      categories: grouped,
    };
  }

  /**
   * Ensures the Discord-style `@everyone` base role (`Members`) exists for the
   * tenant and is attached to every company membership.
   */
  static async ensureMembersDefaultRole(companyId: string, tx: any = rawPrisma) {
    let membersRole = await tx.role.findFirst({
      where: { companyId, name: 'Members' },
    });

    if (!membersRole) {
      membersRole = await tx.role.create({
        data: {
          companyId,
          name: 'Members',
          description: 'Default base role automatically assigned to all company members (like @everyone).',
          colorHex: 0x64748B,
          priority: 100,
          isSystem: true,
        },
      });
    }

    const memberships = await tx.companyMembership.findMany({
      where: { companyId },
      select: { id: true },
    });
    if (memberships.length > 0) {
      await tx.membershipRole.createMany({
        data: memberships.map((m: { id: string }) => ({
          membershipId: m.id,
          roleId: membersRole.id,
        })),
        skipDuplicates: true,
      });
    }

    return membersRole;
  }

  /**
   * List all company roles with their permission keys and assigned member counts.
   */
  static async listRoles(companyId: string) {
    await this.ensureMembersDefaultRole(companyId);
    const roles = await rawPrisma.role.findMany({
      where: { companyId },
      include: {
        permissions: {
          include: {
            permission: true,
          },
        },
        _count: {
          select: {
            memberships: true,
          },
        },
      },
      orderBy: { priority: 'asc' },
    });

    return roles.map((r) => ({
      id: r.id,
      name: r.name,
      description: r.description,
      colorHex: r.colorHex,
      priority: r.priority,
      isSystem: r.isSystem,
      memberCount: r._count.memberships,
      permissionKeys: r.permissions.map((rp) => rp.permission.key),
    }));
  }

  /**
   * Create a new custom role with permissions.
   */
  static async createRole(companyId: string, input: CreateRoleInput) {
    const existing = await rawPrisma.role.findUnique({
      where: { companyId_name: { companyId, name: input.name } },
    });

    if (existing) {
      throw new BadRequestError(`A role named '${input.name}' already exists in this company.`);
    }

    // Resolve permission IDs from keys
    const permissions = await rawPrisma.permission.findMany({
      where: { key: { in: input.permissionKeys } },
    });

    const role = await rawPrisma.role.create({
      data: {
        companyId,
        name: input.name,
        description: input.description,
        colorHex: input.colorHex,
        priority: input.priority,
        permissions: {
          create: permissions.map((p) => ({ permissionId: p.id })),
        },
      },
      include: {
        permissions: {
          include: {
            permission: true,
          },
        },
      },
    });

    return {
      id: role.id,
      name: role.name,
      description: role.description,
      colorHex: role.colorHex,
      priority: role.priority,
      isSystem: role.isSystem,
      permissionKeys: role.permissions.map((rp) => rp.permission.key),
    };
  }

  /**
   * Update an existing role.
   */
  static async updateRole(companyId: string, roleId: string, input: UpdateRoleInput) {
    const role = await rawPrisma.role.findFirst({
      where: { id: roleId, companyId },
    });

    if (!role) {
      throw new NotFoundError('Role', roleId);
    }

    const isMembersDefault = role.name === 'Members';

    // Prevent permission stripping or renaming on built-in system roles such as Owner (STRIDE: EoP).
    // The `@everyone`-style `Members` base role may have its permissions edited, but cannot be renamed/re-ranked.
    if (role.isSystem && !isMembersDefault) {
      throw new ForbiddenError('System default roles (e.g. Owner, Cashier) cannot be modified.');
    }

    return rawPrisma.$transaction(async (tx) => {
      // If permission keys are provided, re-sync role_permissions
      if (input.permissionKeys) {
        await tx.rolePermission.deleteMany({ where: { roleId } });

        const permissions = await tx.permission.findMany({
          where: { key: { in: input.permissionKeys } },
        });

        await tx.rolePermission.createMany({
          data: permissions.map((p) => ({ roleId, permissionId: p.id })),
        });
      }

      const updated = await tx.role.update({
        where: { id: roleId },
        data: {
          name: isMembersDefault ? 'Members' : input.name,
          description: input.description,
          colorHex: input.colorHex,
          priority: isMembersDefault ? 100 : input.priority,
        },
        include: {
          permissions: {
            include: {
              permission: true,
            },
          },
        },
      });

      return {
        id: updated.id,
        name: updated.name,
        description: updated.description,
        colorHex: updated.colorHex,
        priority: updated.priority,
        isSystem: updated.isSystem,
        permissionKeys: updated.permissions.map((rp) => rp.permission.key),
      };
    });
  }

  /**
   * Delete a non-system role.
   */
  static async deleteRole(companyId: string, roleId: string) {
    const role = await rawPrisma.role.findFirst({
      where: { id: roleId, companyId },
    });

    if (!role) {
      throw new NotFoundError('Role', roleId);
    }

    if (role.isSystem) {
      throw new BadRequestError('System default roles (e.g. Owner, Cashier) cannot be deleted.');
    }

    await rawPrisma.role.delete({ where: { id: roleId } });
    return { success: true, message: `Role '${role.name}' deleted successfully.` };
  }
}
