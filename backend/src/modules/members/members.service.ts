import crypto from 'node:crypto';
import bcrypt from 'bcrypt';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { RbacService } from '../rbac/rbac.service.js';
import {
  BadRequestError,
  ConflictError,
  NotFoundError,
  UnauthorizedError,
} from '../../core/errors/app.error.js';
import { InviteMemberInput, AcceptInviteInput, UpdateMemberRolesInput } from './members.schemas.js';

export class MembersService {
  /**
   * Invite an employee or external contractor with optional JIT expiration date.
   */
  static async inviteMember(companyId: string, input: InviteMemberInput) {
    const role = await rawPrisma.role.findFirst({
      where: { id: input.roleId, companyId },
    });

    if (!role) {
      throw new NotFoundError('Role', input.roleId);
    }

    // Check if user is already a member
    const existingUser = await rawPrisma.user.findUnique({
      where: { email: input.email.toLowerCase() },
      include: {
        memberships: {
          where: { companyId },
        },
      },
    });

    if (existingUser && existingUser.memberships.length > 0) {
      throw new ConflictError('This user is already a member of this company.');
    }

    // Generate secure single-use token
    const token = crypto.randomBytes(32).toString('hex');
    const tokenHash = crypto.createHash('sha256').update(token).digest('hex');

    // Calculate expiration for invitation (7 days to accept)
    const inviteExpiresAt = new Date();
    inviteExpiresAt.setDate(inviteExpiresAt.getDate() + 7);

    // If validDays is specified (JIT access), compute the membership expiry date
    let membershipExpiresAt: Date | null = null;
    if (input.validDays) {
      membershipExpiresAt = new Date();
      membershipExpiresAt.setDate(membershipExpiresAt.getDate() + input.validDays);
    }

    const invitation = await rawPrisma.invitation.create({
      data: {
        companyId,
        email: input.email.toLowerCase(),
        tokenHash,
        roleId: role.id,
        expiresAt: inviteExpiresAt,
        membershipExpiresAt,
      },
      include: {
        role: true,
      },
    });

    const publicBaseUrl = (process.env.APP_PUBLIC_URL || 'http://localhost:3000').replace(/\/+$/, '');
    return {
      invitationId: invitation.id,
      email: invitation.email,
      roleName: invitation.role.name,
      token, // Return raw token for sending via email or direct link
      inviteLink: `${publicBaseUrl}/api/v1/members/accept-invite?token=${token}`,
      expiresAt: invitation.expiresAt,
      jitAccessDays: input.validDays ?? null,
      membershipExpiresAt,
    };
  }

  /**
   * Accept an employee invitation.
   */
  static async acceptInvite(input: AcceptInviteInput) {
    const tokenHash = crypto.createHash('sha256').update(input.token).digest('hex');

    const invitation = await rawPrisma.invitation.findUnique({
      where: { tokenHash },
      include: {
        company: true,
        role: true,
      },
    });

    if (!invitation || invitation.usedAt) {
      throw new BadRequestError('Invalid or expired invitation token.');
    }

    if (invitation.expiresAt < new Date()) {
      throw new BadRequestError('This invitation has expired. Please ask the company owner for a new invite.');
    }

    const passwordHash = await bcrypt.hash(input.password, 10);

    return rawPrisma.$transaction(async (tx) => {
      // Create or verify existing user so invite redemption cannot hijack an existing account's JWT.
      let user = await tx.user.findUnique({
        where: { email: invitation.email },
      });

      if (user) {
        const passwordMatches = await bcrypt.compare(input.password, user.passwordHash);
        if (!passwordMatches) {
          throw new UnauthorizedError(
            'An account already exists for this email. Provide your existing password to accept this invitation.'
          );
        }

        const existingMembership = await tx.companyMembership.findUnique({
          where: {
            companyId_userId: {
              companyId: invitation.companyId,
              userId: user.id,
            },
          },
        });
        if (existingMembership) {
          throw new ConflictError('You are already a member of this company.');
        }
      } else {
        user = await tx.user.create({
          data: {
            email: invitation.email,
            passwordHash,
            fullName: input.fullName,
            phone: input.phone,
          },
        });
      }

      // Apply JIT contractor expiry stored on the invitation record.
      const membership = await tx.companyMembership.create({
        data: {
          companyId: invitation.companyId,
          userId: user.id,
          status: 'ACTIVE',
          expiresAt: invitation.membershipExpiresAt,
        },
      });

      // Link invited Role + mandatory Members default role
      const membersRole = await RbacService.ensureMembersDefaultRole(invitation.companyId, tx);
      const roleIdsToAssign = Array.from(new Set([invitation.roleId, membersRole.id]));
      await tx.membershipRole.createMany({
        data: roleIdsToAssign.map((roleId) => ({
          membershipId: membership.id,
          roleId,
        })),
        skipDuplicates: true,
      });

      // Mark invitation as redeemed
      await tx.invitation.update({
        where: { id: invitation.id },
        data: { usedAt: new Date() },
      });

      return {
        company: {
          id: invitation.company.id,
          name: invitation.company.name,
        },
        user: {
          id: user.id,
          email: user.email,
          fullName: user.fullName,
        },
        role: invitation.role.name,
      };
    });
  }

  /**
   * Transfer company ownership to another active member.
   */
  static async transferOwnership(companyId: string, currentOwnerUserId: string, newOwnerUserId: string) {
    if (currentOwnerUserId === newOwnerUserId) {
      throw new BadRequestError('Cannot transfer ownership to yourself.');
    }

    return rawPrisma.$transaction(async (tx) => {
      const targetMembership = await tx.companyMembership.findFirst({
        where: {
          companyId,
          OR: [
            { userId: newOwnerUserId },
            { id: newOwnerUserId },
          ],
        },
        include: { user: true },
      });

      if (!targetMembership || targetMembership.status !== 'ACTIVE') {
        throw new NotFoundError('Target active member not found in company');
      }

      const ownerRole = await tx.role.findFirst({
        where: { companyId, name: 'Owner', isSystem: true },
      });
      if (!ownerRole) {
        throw new NotFoundError('System Owner role not found');
      }

      const currentMembership = await tx.companyMembership.findUnique({
        where: { companyId_userId: { companyId, userId: currentOwnerUserId } },
      });
      if (!currentMembership) {
        throw new NotFoundError('Current owner membership not found');
      }

      await tx.membershipRole.deleteMany({
        where: { membershipId: currentMembership.id, roleId: ownerRole.id },
      });

      const managerRole = await tx.role.findFirst({
        where: { companyId, name: { in: ['Manager', 'Accountant'] } },
      });
      if (managerRole) {
        await tx.membershipRole.create({
          data: { membershipId: currentMembership.id, roleId: managerRole.id },
        });
      }

      await tx.membershipRole.create({
        data: { membershipId: targetMembership.id, roleId: ownerRole.id },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          userId: currentOwnerUserId,
          action: 'COMPANY_OWNERSHIP_TRANSFERRED',
          entityType: 'Company',
          entityId: companyId,
          newState: {
            previousOwnerId: currentOwnerUserId,
            newOwnerId: newOwnerUserId,
            newOwnerEmail: targetMembership.user.email,
          },
        },
      });

      return {
        success: true,
        message: `Ownership successfully transferred to ${targetMembership.user.fullName} (${targetMembership.user.email}).`,
      };
    });
  }

  /**
   * List all members of a company with roles and JIT expiry dates.
   */
  static async listMembers(companyId: string) {
    await RbacService.ensureMembersDefaultRole(companyId);
    const memberships = await rawPrisma.companyMembership.findMany({
      where: { companyId },
      include: {
        user: {
          select: {
            id: true,
            email: true,
            fullName: true,
            phone: true,
            isMfaEnabled: true,
          },
        },
        roles: {
          include: {
            role: true,
          },
        },
      },
      orderBy: { joinedAt: 'asc' },
    });

    return memberships.map((m) => {
      const isExpired = m.expiresAt ? m.expiresAt < new Date() : false;
      return {
        membershipId: m.id,
        user: m.user,
        status: isExpired ? 'EXPIRED' : m.status,
        joinedAt: m.joinedAt,
        expiresAt: m.expiresAt,
        isJitTemporaryAccess: Boolean(m.expiresAt),
        roles: m.roles.map((mr) => ({
          id: mr.role.id,
          name: mr.role.name,
          colorHex: mr.role.colorHex,
          priority: mr.role.priority,
        })),
      };
    });
  }

  /**
   * Update roles and/or JIT expiration for an existing member.
   */
  static async updateMemberRoles(companyId: string, membershipId: string, input: UpdateMemberRolesInput) {
    const membership = await rawPrisma.companyMembership.findFirst({
      where: { id: membershipId, companyId },
    });

    if (!membership) {
      throw new NotFoundError('Member', membershipId);
    }

    // Verify every explicitly requested role belongs to this company BEFORE mutating/ensuring defaults
    // (prevents cross-tenant privilege injection cleanly and avoids extra queries on invalid payloads).
    const requestedRoleIds = Array.from(new Set(input.roleIds));
    if (requestedRoleIds.length > 0) {
      const validRoles = await rawPrisma.role.findMany({
        where: { id: { in: requestedRoleIds }, companyId },
        select: { id: true },
      });
      const validRoleSet = new Set(validRoles.map((r) => r.id));
      const missingRoleId = requestedRoleIds.find((id) => !validRoleSet.has(id));
      if (missingRoleId) {
        throw new NotFoundError('Role', missingRoleId);
      }
    }

    // Always preserve the mandatory `Members` default role (`@all` / `@everyone`) alongside selected roles.
    const membersRole = await RbacService.ensureMembersDefaultRole(companyId);
    const uniqueRoleIds = Array.from(new Set([...requestedRoleIds, membersRole.id]));

    return rawPrisma.$transaction(async (tx) => {
      // Clear existing roles
      await tx.membershipRole.deleteMany({
        where: { membershipId },
      });

      // Assign verified tenant roles
      await tx.membershipRole.createMany({
        data: uniqueRoleIds.map((roleId) => ({
          membershipId,
          roleId,
        })),
      });

      // Update expiry if provided
      const updated = await tx.companyMembership.update({
        where: { id: membershipId },
        data: {
          expiresAt: input.expiresAt ? new Date(input.expiresAt) : input.expiresAt === null ? null : undefined,
        },
        include: {
          user: true,
          roles: {
            include: {
              role: true,
            },
          },
        },
      });

      return {
        membershipId: updated.id,
        user: updated.user.fullName,
        roles: updated.roles.map((r) => r.role.name),
        expiresAt: updated.expiresAt,
      };
    });
  }

  /**
   * Suspend or revoke an employee's access immediately.
   */
  static async revokeMember(companyId: string, membershipId: string) {
    const membership = await rawPrisma.companyMembership.findFirst({
      where: { id: membershipId, companyId },
      include: {
        roles: {
          include: {
            role: true,
          },
        },
      },
    });

    if (!membership) {
      throw new NotFoundError('Member', membershipId);
    }

    // Prevent suspending the Owner
    const isOwner = membership.roles.some((r) => r.role.priority === 0);
    if (isOwner) {
      throw new BadRequestError('Cannot revoke or suspend the primary company Owner.');
    }

    await rawPrisma.companyMembership.update({
      where: { id: membershipId },
      data: { status: 'SUSPENDED' },
    });

    return { success: true, message: 'Member access has been revoked.' };
  }
}
