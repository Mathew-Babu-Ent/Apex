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
   * List all company roles with their permission keys and assigned member counts.
   */
  static async listRoles(companyId: string) {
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

    // Prevent permission stripping or renaming on built-in system roles such as Owner (STRIDE: EoP).
    if (role.isSystem) {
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
          name: input.name,
          description: input.description,
          colorHex: input.colorHex,
          priority: input.priority,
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
