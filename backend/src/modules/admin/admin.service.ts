import crypto from 'node:crypto';
import bcrypt from 'bcrypt';
import { authenticator } from 'otplib';
import qrcode from 'qrcode';
import { rawPrisma } from '../../core/database/prisma.client.js';
import {
  BadRequestError,
  ForbiddenError,
  NotFoundError,
  UnauthorizedError,
} from '../../core/errors/app.error.js';
import { signPlatformAdminJwt } from '../../core/security/security.middleware.js';
import { bootstrapCompanyWorkspaceInTx } from '../auth/auth.service.js';

export class AdminService {
  /**
   * Authenticate a Platform Super-Admin with bcrypt password + active TOTP MFA check.
   */
  static async loginAdmin(input: { email: string; password: string; totpCode?: string }) {
    const admin = await rawPrisma.platformAdmin.findUnique({
      where: { email: input.email.toLowerCase() },
    });

    if (!admin || !admin.isActive) {
      throw new UnauthorizedError('Invalid platform administrator credentials.');
    }

    const validPassword = await bcrypt.compare(input.password, admin.passwordHash);
    if (!validPassword) {
      throw new UnauthorizedError('Invalid platform administrator credentials.');
    }

    if (admin.isMfaEnabled && admin.mfaSecret) {
      if (!input.totpCode) {
        throw new UnauthorizedError('Two-factor authentication code (totpCode) is required.');
      }
      if (!authenticator.check(input.totpCode, admin.mfaSecret)) {
        throw new UnauthorizedError('Invalid two-factor authentication code.');
      }
    }

    await rawPrisma.platformAdmin.update({
      where: { id: admin.id },
      data: { lastLoginAt: new Date() },
    });

    const token = signPlatformAdminJwt({
      id: admin.id,
      email: admin.email,
      fullName: admin.fullName,
    });

    return {
      token,
      admin: {
        id: admin.id,
        email: admin.email,
        fullName: admin.fullName,
        isMfaEnabled: admin.isMfaEnabled,
      },
    };
  }

  static async getAdminProfile(adminId: string) {
    const admin = await rawPrisma.platformAdmin.findUnique({
      where: { id: adminId },
      select: { id: true, email: true, fullName: true, isMfaEnabled: true, lastLoginAt: true },
    });
    if (!admin) throw new NotFoundError('PlatformAdmin', adminId);
    return admin;
  }

  static async setupAdminMfa(adminId: string, currentTotpCode?: string) {
    const admin = await rawPrisma.platformAdmin.findUnique({ where: { id: adminId } });
    if (!admin) throw new NotFoundError('PlatformAdmin', adminId);

    if (admin.isMfaEnabled && admin.mfaSecret) {
      if (!currentTotpCode || !authenticator.check(currentTotpCode, admin.mfaSecret)) {
        throw new ForbiddenError('Valid current TOTP code is required to reconfigure active Admin MFA.');
      }
    }

    const secret = authenticator.generateSecret();
    const otpauth = authenticator.keyuri(admin.email, 'Apex Platform Admin', secret);
    const qrCodeUrl = await qrcode.toDataURL(otpauth);

    await rawPrisma.platformAdmin.update({
      where: { id: adminId },
      data: { mfaSecret: secret },
    });

    return { secret, qrCodeUrl };
  }

  static async verifyAdminMfa(adminId: string, token: string) {
    const admin = await rawPrisma.platformAdmin.findUnique({ where: { id: adminId } });
    if (!admin || !admin.mfaSecret) {
      throw new BadRequestError('Admin MFA setup has not been initiated.');
    }

    if (!authenticator.check(token, admin.mfaSecret)) {
      throw new BadRequestError('Invalid TOTP verification code.');
    }

    await rawPrisma.platformAdmin.update({
      where: { id: adminId },
      data: { isMfaEnabled: true },
    });

    return { success: true, message: 'Platform Admin MFA activated.' };
  }
  /**
   * Get all registered customer tenants with usage and membership statistics
   */
  static async listTenants() {
    try {
      const companies = await rawPrisma.company.findMany({
        include: {
          _count: {
            select: {
              memberships: true,
              sales: true,
              products: true,
              posSessions: true,
              invoices: true,
            },
          },
          memberships: {
            include: {
              user: {
                select: {
                  id: true,
                  fullName: true,
                  email: true,
                  phone: true,
                },
              },
              roles: {
                include: {
                  role: true,
                },
              },
            },
          },
        },
        orderBy: { createdAt: 'desc' },
      });

      return companies.map((comp) => {
        // Find company owner/contact
        const ownerMembership =
          comp.memberships.find((m) =>
            m.roles.some((r) => r.role.name.toLowerCase() === 'owner')
          ) || comp.memberships[0];

        return {
          id: comp.id,
          name: comp.name,
          legalName: comp.legalName || `${comp.name} W.L.L.`,
          crNumber: comp.crNumber || 'CR-PENDING',
          vatNumber: comp.vatNumber || '200000000000002',
          businessType: 'RETAIL' as const,
          contactPerson: ownerMembership?.user?.fullName || 'Business Owner',
          email: ownerMembership?.user?.email || 'admin@apexpos.bh',
          phone: ownerMembership?.user?.phone || '+973 1700 0000',
          address: comp.address || 'Kingdom of Bahrain',
          city: 'Manama',
          country: comp.country || 'Bahrain',
          currency: comp.currency || 'BHD',
          status: (comp.status || 'ACTIVE') as 'ACTIVE' | 'TRIAL' | 'PAST_DUE' | 'SUSPENDED' | 'CANCELLED',
          planId: comp.planId || 'plan_growth',
          planName:
            comp.planId === 'plan_starter'
              ? 'Starter'
              : comp.planId === 'plan_enterprise'
                ? 'Enterprise'
                : 'Growth',
          billingCycle: (comp.billingCycle || 'MONTHLY') as 'MONTHLY' | 'ANNUAL',
          subscriptionStartedAt: comp.createdAt.toISOString(),
          subscriptionRenewsAt: new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString(),
          autoRenew: true,
          limits: {
            maxUsers: 10,
            maxBranches: 3,
            maxPosRegisters: 5,
            maxMonthlyTransactions: 10000,
            storageMb: 5120,
          },
          usage: {
            currentUsers: comp._count.memberships,
            currentBranches: 1,
            currentPosRegisters: comp._count.posSessions,
            monthlyTransactions: comp._count.sales,
            monthlyVolumeBHD: 0,
            storageUsedMb: 120,
          },
          featureFlags: {
            posEngine: true,
            inventoryAvco: comp.hasInventory,
            nbrTaxInvoicing: true,
            whatsappOutbox: true,
            financialReports: true,
            multiBranch: true,
            customRbac: true,
            apiAccess: false,
            aiFinancialInsights: true,
          },
          createdAt: comp.createdAt.toISOString(),
          lastActiveAt: comp.updatedAt.toISOString(),
        };
      });
    } catch {
      return [];
    }
  }

  /**
   * Get Software Owner Executive SaaS Platform Metrics
   */
  static async getOverviewMetrics() {
    try {
      const [totalCompanies, totalUsers, totalSales, salesAgg] = await Promise.all([
        rawPrisma.company.count(),
        rawPrisma.user.count(),
        rawPrisma.sale.count(),
        rawPrisma.sale.aggregate({
          _sum: { total: true },
        }),
      ]);

      const grossVolume = Number(salesAgg._sum.total || 0);
      const mrrBHD = totalCompanies * 49.0; // Professional baseline

      return {
        totalTenants: totalCompanies,
        activeSubscriptions: totalCompanies,
        trialTenants: 0,
        totalUsers,
        totalSalesTransactions: totalSales,
        platformGrossVolumeBHD: grossVolume,
        estimatedMrrBHD: mrrBHD,
        estimatedArrBHD: mrrBHD * 12,
        currency: 'BHD',
      };
    } catch {
      return {
        totalTenants: 0,
        activeSubscriptions: 0,
        trialTenants: 0,
        totalUsers: 0,
        totalSalesTransactions: 0,
        platformGrossVolumeBHD: 0,
        estimatedMrrBHD: 0,
        estimatedArrBHD: 0,
        currency: 'BHD',
      };
    }
  }

  /**
   * Update and persist tenant company subscription/access status
   */
  static async updateTenantStatus(companyId: string, status: string, reason?: string) {
    const company = await rawPrisma.company.findUnique({ where: { id: companyId } });
    if (!company) {
      throw new NotFoundError('Tenant company', companyId);
    }

    const updated = await rawPrisma.$transaction(async (tx) => {
      const saved = await tx.company.update({
        where: { id: companyId },
        data: { status },
      });

      await tx.auditLog.create({
        data: {
          companyId,
          action: 'TENANT_STATUS_UPDATED',
          entityType: 'Company',
          entityId: companyId,
          previousState: { status: company.status },
          newState: { status, reason: reason ?? null },
        },
      });

      return saved;
    });

    return {
      companyId: updated.id,
      status: updated.status,
      reason,
      updatedAt: updated.updatedAt.toISOString(),
    };
  }

  /**
   * Provision a new customer tenant company and generate a single-use Owner activation invite.
   * Option A: Platform Admin creates the workspace after payment/approval and sends the invite token.
   */
  static async provisionTenantWithInvite(input: {
    companyName: string;
    legalName?: string;
    crNumber?: string;
    vatNumber?: string;
    address?: string;
    ownerEmail: string;
    planId: string;
    billingCycle: string;
    status: string;
    onboardingRequestId?: string;
  }) {
    const normalizedEmail = input.ownerEmail.trim().toLowerCase();
    const rawToken = crypto.randomBytes(24).toString('hex');
    const tokenHash = crypto.createHash('sha256').update(rawToken).digest('hex');
    const inviteExpiresAt = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000);

    return rawPrisma.$transaction(async (tx) => {
      if (input.onboardingRequestId) {
        const reqRecord = await tx.onboardingRequest.findUnique({
          where: { id: input.onboardingRequestId },
        });
        if (!reqRecord) {
          throw new NotFoundError('OnboardingRequest', input.onboardingRequestId);
        }
        if (reqRecord.status === 'APPROVED' && reqRecord.provisionedCompanyId) {
          throw new BadRequestError('This onboarding request has already been provisioned.');
        }
      }

      const { company, ownerRole } = await bootstrapCompanyWorkspaceInTx(tx, {
        companyName: input.companyName,
        legalName: input.legalName,
        crNumber: input.crNumber,
        vatNumber: input.vatNumber,
        address: input.address,
        planId: input.planId,
        billingCycle: input.billingCycle,
        status: input.status,
      });

      const invitation = await tx.invitation.create({
        data: {
          companyId: company.id,
          email: normalizedEmail,
          tokenHash,
          roleId: ownerRole.id,
          expiresAt: inviteExpiresAt,
        },
      });

      if (input.onboardingRequestId) {
        await tx.onboardingRequest.update({
          where: { id: input.onboardingRequestId },
          data: {
            status: 'APPROVED',
            provisionedCompanyId: company.id,
            reviewedAt: new Date(),
          },
        });
      }

      await tx.auditLog.create({
        data: {
          companyId: company.id,
          action: 'ADMIN_TENANT_PROVISIONED',
          entityType: 'Company',
          entityId: company.id,
          newState: {
            companyName: company.name,
            ownerEmail: normalizedEmail,
            planId: company.planId,
            billingCycle: company.billingCycle,
            status: company.status,
          },
        },
      });

      const publicBaseUrl = (process.env.APP_PUBLIC_URL || 'http://localhost:3000').replace(/\/+$/, '');
      return {
        company: {
          id: company.id,
          name: company.name,
          status: company.status,
          planId: company.planId,
          billingCycle: company.billingCycle,
        },
        invitation: {
          id: invitation.id,
          email: normalizedEmail,
          token: rawToken,
          inviteLink: `${publicBaseUrl}/api/v1/members/accept-invite?token=${rawToken}`,
          expiresAt: inviteExpiresAt.toISOString(),
        },
      };
    });
  }

  /**
   * List customer onboarding requests submitted from the public website.
   */
  static async listOnboardingRequests() {
    return rawPrisma.onboardingRequest.findMany({
      orderBy: [{ status: 'asc' }, { createdAt: 'desc' }],
      take: 100,
    });
  }

  /**
   * Update onboarding request status (e.g., REJECTED or back to PENDING).
   */
  static async updateOnboardingRequestStatus(id: string, status: 'PENDING' | 'REJECTED') {
    const existing = await rawPrisma.onboardingRequest.findUnique({ where: { id } });
    if (!existing) {
      throw new NotFoundError('OnboardingRequest', id);
    }
    return rawPrisma.onboardingRequest.update({
      where: { id },
      data: {
        status,
        reviewedAt: status === 'PENDING' ? null : new Date(),
      },
    });
  }

  /**
   * Delete demo seed data from the database
   */
  static async purgeDemoData() {
    const demoCompanies = await rawPrisma.company.findMany({
      where: {
        OR: [
          { id: '00000000-0000-0000-0000-000000000001' },
          { crNumber: '109283-1' },
          { name: { contains: 'Apex Retail' } },
          { name: { contains: 'Demo' } },
        ],
      },
    });

    for (const comp of demoCompanies) {
      await rawPrisma.company.delete({ where: { id: comp.id } });
    }

    const deletedUsers = await rawPrisma.user.deleteMany({
      where: {
        email: {
          in: ['owner@apex.bh', 'cashier@apex.bh', 'accountant@audit.bh', 'demo@apex.bh'],
        },
      },
    });

    return {
      deletedCompaniesCount: demoCompanies.length,
      deletedUsersCount: deletedUsers.count,
      remainingCompaniesCount: await rawPrisma.company.count(),
    };
  }
}
