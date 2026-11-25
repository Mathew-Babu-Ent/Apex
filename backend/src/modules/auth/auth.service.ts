import bcrypt from 'bcrypt';
import { authenticator } from 'otplib';
import qrcode from 'qrcode';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { AppError, BadRequestError, ConflictError, ForbiddenError, UnauthorizedError } from '../../core/errors/app.error.js';
import { RegisterCompanyInput, LoginInput } from './auth.schemas.js';
import {
  STANDARD_BAHRAIN_ACCOUNTS,
  SYSTEM_PERMISSIONS,
} from '../../core/constants/bahrain-accounts.constant.js';

export class AuthService {
  /**
   * Register a new company and primary owner atomically.
   */
  static async registerCompany(input: RegisterCompanyInput) {
    const existingUser = await rawPrisma.user.findUnique({
      where: { email: input.ownerEmail.toLowerCase() },
    });

    if (existingUser) {
      throw new ConflictError('A user with this email address already exists.');
    }

    const passwordHash = await bcrypt.hash(input.ownerPassword, 10);
    const currentYear = new Date().getFullYear();

    return rawPrisma.$transaction(async (tx) => {
      // 1. Create Company
      const company = await tx.company.create({
        data: {
          name: input.companyName,
          legalName: input.legalName || input.companyName,
          crNumber: input.crNumber,
          vatNumber: input.vatNumber,
          address: input.address,
          currency: 'BHD',
          currencyDecimals: 3,
          country: 'BHR',
          timezone: 'Asia/Bahrain',
          hasInventory: true,
        },
      });

      // 2. Create Owner User
      const user = await tx.user.create({
        data: {
          email: input.ownerEmail.toLowerCase(),
          passwordHash,
          fullName: input.ownerFullName,
          phone: input.ownerPhone,
          isMfaEnabled: false,
        },
      });

      // 3. Create Company Membership
      const membership = await tx.companyMembership.create({
        data: {
          companyId: company.id,
          userId: user.id,
          status: 'ACTIVE',
        },
      });

      // 4. Batch-create Standard Chart of Accounts (single round-trip for cross-region Neon latency)
      await tx.account.createMany({
        data: STANDARD_BAHRAIN_ACCOUNTS.map((acc) => ({
          companyId: company.id,
          code: acc.code,
          name: acc.name,
          category: acc.category,
          normalBalance: acc.normalBalance,
          isSystem: acc.isSystem,
        })),
      });

      const createdAccounts = await tx.account.findMany({
        where: { companyId: company.id, code: { in: ['6010', '6020', '6030', '6040', '6050', '6060', '6090'] } },
        select: { id: true, code: true },
      });
      const accIdByCode = new Map(createdAccounts.map((a) => [a.code, a.id]));
      const defaultExpenseCats = [
        { name: 'Rent & Lease', code: '6010' },
        { name: 'Salaries & Wages', code: '6020' },
        { name: 'Electricity & Water (EWA)', code: '6030' },
        { name: 'Internet & Telecom', code: '6040' },
        { name: 'Marketing & Advertising', code: '6050' },
        { name: 'Office Supplies', code: '6060' },
        { name: 'Other', code: '6090' },
      ];
      await tx.expenseCategory.createMany({
        data: defaultExpenseCats.map((c) => ({
          companyId: company.id,
          name: c.name,
          defaultAccountId: accIdByCode.get(c.code),
        })),
        skipDuplicates: true,
      });

      // 5. Ensure System Permissions exist on fresh databases and create Owner Role
      let permissions = await tx.permission.findMany();
      if (permissions.length < SYSTEM_PERMISSIONS.length) {
        await tx.permission.createMany({
          data: [...SYSTEM_PERMISSIONS],
          skipDuplicates: true,
        });
        permissions = await tx.permission.findMany();
      }

      const ownerRole = await tx.role.create({
        data: {
          companyId: company.id,
          name: 'Owner',
          description: 'Full administrative ownership and company management',
          priority: 0,
          colorHex: 4937059, // Indigo
          isSystem: true,
          permissions: {
            create: permissions.map((p) => ({ permissionId: p.id })),
          },
        },
      });

      // Also create default template roles (Cashier, Accountant, Manager)
      const cashierPerms = permissions.filter((p) =>
        ['sales.view', 'sales.create', 'sales.discount', 'invoicing.view', 'invoicing.create', 'inventory.view'].includes(p.key)
      );
      await tx.role.create({
        data: {
          companyId: company.id,
          name: 'Cashier',
          description: 'Frontline sales and customer checkout',
          priority: 50,
          colorHex: 1096065, // Green
          isSystem: true,
          permissions: {
            create: cashierPerms.map((p) => ({ permissionId: p.id })),
          },
        },
      });

      const accountantPerms = permissions.filter(
        (p) =>
          p.category === 'Accounting' ||
          p.category === 'Invoicing' ||
          p.category === 'Purchases' ||
          p.category === 'Expenses' ||
          p.key.startsWith('analytics.')
      );
      await tx.role.create({
        data: {
          companyId: company.id,
          name: 'Accountant',
          description: 'Accounting ledger, purchases, expenses, and financial reports',
          priority: 30,
          colorHex: 3900150, // Blue
          isSystem: true,
          permissions: {
            create: accountantPerms.map((p) => ({ permissionId: p.id })),
          },
        },
      });

      // 6. Assign Owner Role to membership
      await tx.membershipRole.create({
        data: {
          membershipId: membership.id,
          roleId: ownerRole.id,
        },
      });

      // 7. Batch-initialize Document Sequences
      await tx.documentSequence.createMany({
        data: [
          'INVOICE',
          'RECEIPT',
          'JOURNAL_ENTRY',
          'PURCHASE_BILL',
          'CREDIT_NOTE',
          'VENDOR_CREDIT',
          'ESTIMATE',
          'PURCHASE_ORDER',
          'RECEIPT_VOUCHER',
          'PAYMENT_VOUCHER',
          'DELIVERY_NOTE',
          'BANK_RECONCILIATION',
        ].map((docType) => ({
          companyId: company.id,
          docType,
          year: currentYear,
          currentValue: 0,
        })),
      });

      // 8. Audit Log
      await tx.auditLog.create({
        data: {
          companyId: company.id,
          userId: user.id,
          action: 'COMPANY_REGISTERED',
          entityType: 'Company',
          entityId: company.id,
          newState: { companyName: company.name, ownerEmail: user.email },
        },
      });

      return {
        company: {
          id: company.id,
          name: company.name,
          currency: company.currency,
          vatNumber: company.vatNumber,
        },
        user: {
          id: user.id,
          email: user.email,
          fullName: user.fullName,
        },
        roles: ['Owner'],
        permissions: permissions.map((p) => p.key),
      };
    });
  }

  /**
   * Authenticate user with password and return membership & permissions.
   */
  static async login(input: LoginInput) {
    const user = await rawPrisma.user.findUnique({
      where: { email: input.email.toLowerCase() },
      include: {
        memberships: {
          include: {
            company: true,
            roles: {
              include: {
                role: {
                  include: {
                    permissions: {
                      include: {
                        permission: true,
                      },
                    },
                  },
                },
              },
            },
          },
        },
      },
    });

    if (!user) {
      throw new UnauthorizedError('Invalid email or password.');
    }

    const isMatch = await bcrypt.compare(input.password, user.passwordHash);
    if (!isMatch) {
      if (user.memberships.length > 0) {
        await rawPrisma.auditLog.create({
          data: {
            companyId: user.memberships[0].companyId,
            userId: user.id,
            action: 'LOGIN_FAILED',
            entityType: 'User',
            entityId: user.id,
            newState: { reason: 'INVALID_PASSWORD' },
          },
        }).catch(() => {});
      }
      throw new UnauthorizedError('Invalid email or password.');
    }

    // Enforce TOTP MFA whenever enabled AND backed by an enrolled secret (STRIDE: Spoofing).
    if (user.isMfaEnabled && user.mfaSecret) {
      if (!input.totpCode) {
        throw new UnauthorizedError('Two-factor authentication code (totpCode) is required.');
      }
      const isTotpValid = authenticator.check(input.totpCode, user.mfaSecret);
      if (!isTotpValid) {
        if (user.memberships.length > 0) {
          await rawPrisma.auditLog.create({
            data: {
              companyId: user.memberships[0].companyId,
              userId: user.id,
              action: 'MFA_VERIFICATION_FAILED',
              entityType: 'User',
              entityId: user.id,
              newState: { reason: 'INVALID_TOTP' },
            },
          }).catch(() => {});
        }
        throw new UnauthorizedError('Invalid two-factor authentication code.');
      }
    }

    if (user.memberships.length === 0) {
      throw new ForbiddenError('You do not belong to any active company workspace.');
    }

    // Determine target company membership
    let targetMembership = user.memberships[0];

    if (input.companyId) {
      const found = user.memberships.find((m) => m.companyId === input.companyId);
      if (!found) {
        throw new ForbiddenError('You do not have access to the requested company.');
      }
      targetMembership = found;
    } else if (user.memberships.length > 1) {
      // Return multiple companies for selection
      return {
        requiresCompanySelection: true,
        companies: user.memberships.map((m) => ({
          companyId: m.company.id,
          name: m.company.name,
          crNumber: m.company.crNumber,
        })),
      };
    }

    // Verify company status, membership status & JIT Expiration
    if (targetMembership.company.status === 'SUSPENDED' || targetMembership.company.status === 'CANCELLED') {
      throw new ForbiddenError(
        `Company workspace ${targetMembership.company.name} is ${targetMembership.company.status.toLowerCase()}. Please contact Apex support.`
      );
    }

    if (targetMembership.status !== 'ACTIVE') {
      throw new ForbiddenError(`Company membership is ${targetMembership.status.toLowerCase()}. Access denied.`);
    }

    if (targetMembership.expiresAt && targetMembership.expiresAt < new Date()) {
      throw new ForbiddenError(
        `Your temporary access to ${targetMembership.company.name} expired on ${targetMembership.expiresAt.toISOString().split('T')[0]}.`
      );
    }

    // Resolve roles and permissions
    const roles: string[] = [];
    const permissions = new Set<string>();

    for (const mr of targetMembership.roles) {
      roles.push(mr.role.name);
      for (const rp of mr.role.permissions) {
        permissions.add(rp.permission.key);
      }
    }

    return {
      requiresCompanySelection: false,
      user: {
        id: user.id,
        email: user.email,
        fullName: user.fullName,
        isMfaEnabled: user.isMfaEnabled,
        tosAcceptedVersion: user.tosAcceptedVersion,
      },
      company: {
        id: targetMembership.company.id,
        name: targetMembership.company.name,
        currency: targetMembership.company.currency,
        currencyDecimals: targetMembership.company.currencyDecimals,
        vatNumber: targetMembership.company.vatNumber,
        skuPrefix: targetMembership.company.skuPrefix || 'PR',
      },
      roles,
      permissions: Array.from(permissions),
      expiresAt: targetMembership.expiresAt,
    };
  }

  /**
   * Setup TOTP MFA for a user.
   * Requires current TOTP code before rotating an already-active MFA secret (STRIDE: Tampering).
   */
  static async setupMfa(userId: string, currentTotpCode?: string) {
    const user = await rawPrisma.user.findUnique({ where: { id: userId } });
    if (!user) throw new BadRequestError('User not found.');

    if (user.isMfaEnabled && user.mfaSecret) {
      if (!currentTotpCode || !authenticator.check(currentTotpCode, user.mfaSecret)) {
        throw new ForbiddenError('Valid current TOTP code is required to reconfigure active MFA.');
      }
    }

    const secret = authenticator.generateSecret();
    const otpauth = authenticator.keyuri(user.email, 'Apex Business OS', secret);
    const qrCodeUrl = await qrcode.toDataURL(otpauth);

    // Save secret temporarily pending verification
    await rawPrisma.user.update({
      where: { id: userId },
      data: { mfaSecret: secret },
    });

    return {
      secret,
      qrCodeUrl,
    };
  }

  /**
   * Verify TOTP token and enable MFA.
   */
  static async verifyMfa(userId: string, token: string) {
    const user = await rawPrisma.user.findUnique({ where: { id: userId } });
    if (!user || !user.mfaSecret) {
      throw new BadRequestError('MFA has not been initiated. Please setup MFA first.');
    }

    const isValid = authenticator.check(token, user.mfaSecret);
    if (!isValid) {
      throw new BadRequestError('Invalid TOTP verification code.');
    }

    await rawPrisma.user.update({
      where: { id: userId },
      data: { isMfaEnabled: true },
    });

    return { success: true, message: 'MFA successfully activated.' };
  }

  /**
   * Update current user profile.
   */
  static async updateProfile(userId: string, input: { fullName?: string; phone?: string }) {
    const user = await rawPrisma.user.update({
      where: { id: userId },
      data: {
        ...(input.fullName ? { fullName: input.fullName } : {}),
        ...(input.phone !== undefined ? { phone: input.phone } : {}),
      },
      select: {
        id: true,
        email: true,
        fullName: true,
        phone: true,
        isMfaEnabled: true,
        createdAt: true,
        updatedAt: true,
      },
    });

    return { user };
  }

  /**
   * Get company details and invoice settings.
   */
  static async getCompanySettings(companyId: string) {
    const company = await rawPrisma.company.findUnique({
      where: { id: companyId },
      select: {
        id: true,
        name: true,
        legalName: true,
        crNumber: true,
        vatNumber: true,
        currency: true,
        currencyDecimals: true,
        country: true,
        timezone: true,
        address: true,
        skuPrefix: true,
        invoiceSettings: true,
        createdAt: true,
        updatedAt: true,
      },
    });

    if (!company) {
      throw new BadRequestError('Company not found.');
    }

    return { company };
  }

  /**
   * Update company settings and invoice configuration.
   */
  static async updateCompanySettings(
    companyId: string,
    input: {
      name?: string;
      legalName?: string;
      crNumber?: string;
      vatNumber?: string;
      address?: string;
      timezone?: string;
      skuPrefix?: string;
      invoiceSettings?: any;
    }
  ) {
    const company = await rawPrisma.company.update({
      where: { id: companyId },
      data: {
        ...(input.name ? { name: input.name } : {}),
        ...(input.legalName !== undefined ? { legalName: input.legalName } : {}),
        ...(input.crNumber !== undefined ? { crNumber: input.crNumber } : {}),
        ...(input.vatNumber !== undefined ? { vatNumber: input.vatNumber } : {}),
        ...(input.address !== undefined ? { address: input.address } : {}),
        ...(input.timezone ? { timezone: input.timezone } : {}),
        ...(input.skuPrefix ? { skuPrefix: input.skuPrefix.trim().toUpperCase() } : {}),
        ...(input.invoiceSettings !== undefined ? { invoiceSettings: input.invoiceSettings } : {}),
      },
    });

    await rawPrisma.auditLog.create({
      data: {
        companyId,
        action: 'COMPANY_SETTINGS_UPDATED',
        entityType: 'Company',
        entityId: companyId,
        newState: {
          updatedFields: Object.keys(input),
        },
      },
    }).catch(() => {});

    return { company };
  }
}
