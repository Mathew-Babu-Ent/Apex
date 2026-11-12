import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import crypto from 'crypto';
import bcrypt from 'bcrypt';
import jwt from 'jsonwebtoken';
import { authenticator } from 'otplib';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';
import {
  assertTenantOwned,
  buildCorsOriginValidator,
  clampPagination,
  clearRateLimitStore,
  createRateLimiter,
  resolveJwtSecret,
  signReleaseManifest,
  verifyReleaseManifest,
} from '../../src/core/security/security.middleware.js';
import { AuthService } from '../../src/modules/auth/auth.service.js';
import { RbacService } from '../../src/modules/rbac/rbac.service.js';
import { MembersService } from '../../src/modules/members/members.service.js';
import { InvoicingService } from '../../src/modules/invoicing/invoicing.service.js';
import { AdminService } from '../../src/modules/admin/admin.service.js';
import { InventoryService } from '../../src/modules/inventory/inventory.service.js';
import { PosService } from '../../src/modules/pos/pos.service.js';
import { ReleasesService } from '../../src/modules/releases/releases.service.js';

describe('Security Controls & Hardening (STRIDE / DREAD / CVSS v3.1)', () => {
  const originalEnv = { ...process.env };

  beforeEach(() => {
    clearRateLimitStore();
    process.env = { ...originalEnv };
  });

  afterEach(() => {
    vi.restoreAllMocks();
    clearRateLimitStore();
    process.env = { ...originalEnv };
  });

  describe('1. Secret Management & Fail-Closed JWT (STRIDE: Spoofing)', () => {
    it('rejects unset, short, or fallback placeholder JWT_SECRET in production', () => {
      process.env.NODE_ENV = 'production';

      delete process.env.JWT_SECRET;
      expect(() => resolveJwtSecret()).toThrow(/JWT_SECRET/);

      process.env.JWT_SECRET = 'apex_fallback_dev_secret_2026';
      expect(() => resolveJwtSecret()).toThrow(/placeholder/);

      process.env.JWT_SECRET = 'too-short-secret';
      expect(() => resolveJwtSecret()).toThrow(/at least 32 characters/);

      process.env.JWT_SECRET = 'a'.repeat(40);
      expect(resolveJwtSecret()).toBe('a'.repeat(40));
    });

    it('uses an ephemeral high-entropy secret outside production when JWT_SECRET is omitted', () => {
      process.env.NODE_ENV = 'test';
      delete process.env.JWT_SECRET;
      const secret = resolveJwtSecret();
      expect(secret).toMatch(/^[0-9a-f]{64}$/);
      expect(secret).not.toBe('apex_fallback_dev_secret_2026');
    });
  });

  describe('2. Strict CORS Allowlist (STRIDE: Information Disclosure)', () => {
    it('rejects untrusted cross-origin sites and allows explicit allowlist origins', async () => {
      process.env.NODE_ENV = 'production';
      process.env.CORS_ORIGIN = 'https://admin.apex.bh, https://app.apex.bh/';
      const validateOrigin = buildCorsOriginValidator();

      const checkOrigin = (origin: string | undefined) =>
        new Promise<boolean>((resolve, reject) => {
          validateOrigin(origin, (err, allow) => (err ? reject(err) : resolve(allow)));
        });

      await expect(checkOrigin('https://evil-attacker.example')).resolves.toBe(false);
      await expect(checkOrigin('https://admin.apex.bh')).resolves.toBe(true);
      await expect(checkOrigin('https://app.apex.bh')).resolves.toBe(true);
      await expect(checkOrigin(undefined)).resolves.toBe(true);
    });
  });

  describe('3. Platform Admin API Authentication & Key Verification (CVSS 9.8 Remediation)', () => {
    it('fails closed with 503 when ADMIN_API_KEY is unconfigured', async () => {
      delete process.env.ADMIN_API_KEY;
      const app = await buildApp();
      try {
        const res = await app.inject({ method: 'GET', url: '/api/v1/admin/overview' });
        expect(res.statusCode).toBe(503);
        expect(res.json().code).toBe('ADMIN_AUTH_UNCONFIGURED');
      } finally {
        await app.close();
      }
    });

    it('blocks missing (401) and invalid (403) keys across all /api/v1/admin endpoints', async () => {
      process.env.ADMIN_API_KEY = 'super-strong-platform-admin-key-2026';
      const overviewSpy = vi
        .spyOn(AdminService, 'getOverviewMetrics')
        .mockResolvedValue({
          totalTenants: 2,
          activeSubscriptions: 2,
          trialTenants: 0,
          totalUsers: 5,
          totalSalesTransactions: 12,
          platformGrossVolumeBHD: 420.5,
          estimatedMrrBHD: 98,
          estimatedArrBHD: 1176,
          currency: 'BHD',
        });

      const app = await buildApp();
      try {
        const noAuth = await app.inject({ method: 'GET', url: '/api/v1/admin/tenants' });
        expect(noAuth.statusCode).toBe(401);

        const wrongAuth = await app.inject({
          method: 'POST',
          url: '/api/v1/admin/system/purge-demo-data',
          headers: { authorization: 'Bearer wrong-key-attempt' },
        });
        expect(wrongAuth.statusCode).toBe(403);

        const patchNoAuth = await app.inject({
          method: 'PATCH',
          url: '/api/v1/admin/tenants/tenant-1/status',
          payload: { status: 'SUSPENDED', reason: 'test' },
        });
        expect(patchNoAuth.statusCode).toBe(401);

        const validAuth = await app.inject({
          method: 'GET',
          url: '/api/v1/admin/overview',
          headers: { authorization: 'Bearer super-strong-platform-admin-key-2026' },
        });
        expect(validAuth.statusCode).toBe(200);
        expect(overviewSpy).toHaveBeenCalledTimes(1);
      } finally {
        await app.close();
      }
    });
  });

  describe('4. Rate Limiting (STRIDE: Denial of Service / Brute Force)', () => {
    it('blocks excessive requests with HTTP 429 and Retry-After header', async () => {
      const limiter = createRateLimiter({ keyPrefix: 'unit-test-rl', maxRequests: 2, windowMs: 60_000 });
      const headers: Record<string, string> = {};
      const fakeReq = { ip: '192.0.2.10' } as any;
      const fakeReply = {
        header: (k: string, v: string) => {
          headers[k] = v;
        },
      } as any;

      await expect(limiter(fakeReq, fakeReply)).resolves.toBeUndefined();
      await expect(limiter(fakeReq, fakeReply)).resolves.toBeUndefined();
      await expect(limiter(fakeReq, fakeReply)).rejects.toMatchObject({
        statusCode: 429,
        code: 'RATE_LIMIT_EXCEEDED',
      });
      expect(headers['Retry-After']).toBeDefined();
    });
  });

  describe('5. MFA Login Enforcement & Rotation Guard (STRIDE: Spoofing / Tampering)', () => {
    it('requires a valid TOTP code on login and setupMfa when MFA is active', async () => {
      const mfaSecret = authenticator.generateSecret();
      const passwordHash = await bcrypt.hash('CorrectHorse2026!', 4);

      vi.spyOn(rawPrisma.user, 'findUnique').mockResolvedValue({
        id: 'user-mfa-1',
        email: 'owner@mfa-test.bh',
        fullName: 'MFA Owner',
        passwordHash,
        isMfaEnabled: true,
        mfaSecret,
        memberships: [
          {
            companyId: 'comp-1',
            status: 'ACTIVE',
            expiresAt: null,
            company: {
              id: 'comp-1',
              name: 'MFA Co',
              currency: 'BHD',
              currencyDecimals: 3,
              vatNumber: null,
            },
            roles: [
              {
                role: {
                  name: 'Owner',
                  permissions: [{ permission: { key: 'sales.create' } }],
                },
              },
            ],
          },
        ],
      } as any);

      // Missing TOTP code must fail
      await expect(
        AuthService.login({ email: 'owner@mfa-test.bh', password: 'CorrectHorse2026!' })
      ).rejects.toMatchObject({ statusCode: 401 });

      // Wrong TOTP code must fail
      await expect(
        AuthService.login({
          email: 'owner@mfa-test.bh',
          password: 'CorrectHorse2026!',
          totpCode: '000000',
        })
      ).rejects.toMatchObject({ statusCode: 401 });

      // Valid TOTP code succeeds
      const validCode = authenticator.generate(mfaSecret);
      const loginOk = await AuthService.login({
        email: 'owner@mfa-test.bh',
        password: 'CorrectHorse2026!',
        totpCode: validCode,
      });
      expect(loginOk.user?.id).toBe('user-mfa-1');

      // Overwriting active MFA secret without current TOTP must fail with 403
      await expect(AuthService.setupMfa('user-mfa-1')).rejects.toMatchObject({ statusCode: 403 });
    });
  });

  describe('6. Tenant Isolation & System Role Integrity (STRIDE: Tampering / EoP)', () => {
    it('blocks modification of built-in system roles such as Owner', async () => {
      vi.spyOn(rawPrisma.role, 'findFirst').mockResolvedValue({
        id: 'role-owner',
        companyId: 'comp-1',
        name: 'Owner',
        isSystem: true,
      } as any);

      await expect(
        RbacService.updateRole('comp-1', 'role-owner', { permissionKeys: [] })
      ).rejects.toMatchObject({ statusCode: 403 });
    });

    it('rejects assigning foreign-company roleIds in updateMemberRoles', async () => {
      vi.spyOn(rawPrisma.companyMembership, 'findFirst').mockResolvedValue({
        id: 'mem-1',
        companyId: 'comp-A',
      } as any);
      vi.spyOn(rawPrisma.role, 'findMany').mockResolvedValue([] as any);

      await expect(
        MembersService.updateMemberRoles('comp-A', 'mem-1', {
          roleIds: ['role-belonging-to-comp-B'],
        })
      ).rejects.toMatchObject({ statusCode: 404 });
    });

    it('rejects cross-tenant foreign-key references via assertTenantOwned', async () => {
      await expect(
        assertTenantOwned(Promise.resolve(null), 'Customer', 'foreign-customer-id')
      ).rejects.toMatchObject({ statusCode: 404 });
    });

    it('blocks invoice overpayment or mutations on cancelled invoices', async () => {
      vi.spyOn(rawPrisma, '$transaction').mockImplementationOnce(async (cb: any) =>
        cb({
          invoice: {
            findFirst: vi.fn().mockResolvedValue({
              id: 'inv-1',
              companyId: 'comp-1',
              invoiceNumber: 'INV-2026-0001',
              status: 'CANCELLED',
              total: '110.000',
              amountPaid: '0.000',
            }),
          },
        })
      );

      await expect(
        InvoicingService.updateInvoiceStatus('comp-1', 'user-1', 'inv-1', { status: 'PAID' })
      ).rejects.toMatchObject({ statusCode: 400 });

      vi.spyOn(rawPrisma, '$transaction').mockImplementationOnce(async (cb: any) =>
        cb({
          invoice: {
            findFirst: vi.fn().mockResolvedValue({
              id: 'inv-2',
              companyId: 'comp-1',
              invoiceNumber: 'INV-2026-0002',
              status: 'ISSUED',
              total: '50.000',
              amountPaid: '0.000',
            }),
          },
        })
      );

      await expect(
        InvoicingService.updateInvoiceStatus('comp-1', 'user-1', 'inv-2', {
          status: 'PAID',
          amountPaid: 99.0,
        })
      ).rejects.toMatchObject({ statusCode: 400 });
    });
  });

  describe('7. Pagination Clamping (STRIDE: Denial of Service)', () => {
    it('bounds extreme, negative, and non-numeric limit/offset query values', () => {
      expect(clampPagination(undefined, undefined)).toEqual({ limit: 50, offset: 0 });
      expect(clampPagination(999999, -20)).toEqual({ limit: 200, offset: 0 });
      expect(clampPagination(0, -1, 100, 25)).toEqual({ limit: 25, offset: 0 });
      expect(clampPagination('75', '15', 100, 25)).toEqual({ limit: 75, offset: 15 });
    });
  });

  describe('8. InventoryService Cross-Tenant Ownership Guards', () => {
    it('rejects foreign categoryId on createProduct and foreign supplierId on recordPurchaseReceipt', async () => {
      vi.spyOn(rawPrisma.company, 'findUnique').mockResolvedValue({ skuPrefix: 'PR' } as any);
      vi.spyOn(rawPrisma.product, 'findUnique').mockResolvedValue(null);
      vi.spyOn(rawPrisma.productCategory, 'findFirst').mockResolvedValue(null);

      await expect(
        InventoryService.createProduct('comp-A', 'user-1', {
          name: 'Test Item',
          sku: 'PR-100',
          unit: 'PCS',
          purchaseCost: 1.0,
          sellingPrice: 2.0,
          initialStock: 0,
          reorderThreshold: 5,
          taxRate: 10,
          categoryId: 'cat-belongs-to-comp-B',
          paymentMethod: 'CASH',
        })
      ).rejects.toMatchObject({ statusCode: 404 });

      vi.spyOn(rawPrisma, '$transaction').mockImplementationOnce(async (cb: any) =>
        cb({
          product: { findFirst: vi.fn().mockResolvedValue({ id: 'prod-1', companyId: 'comp-A' }) },
          supplier: { findFirst: vi.fn().mockResolvedValue(null) },
        })
      );
      await expect(
        InventoryService.recordPurchaseReceipt('comp-A', 'user-1', {
          productId: 'prod-1',
          quantityReceived: 5,
          unitCost: 2.0,
          supplierId: 'sup-belongs-to-comp-B',
        } as any)
      ).rejects.toMatchObject({ statusCode: 404 });

      vi.spyOn(rawPrisma.productCategory, 'findUnique').mockResolvedValue(null);
      await expect(
        InventoryService.createCategory('comp-A', {
          name: 'Subcat',
          parentId: 'cat-belongs-to-comp-B',
        })
      ).rejects.toMatchObject({ statusCode: 404 });
    });
  });

  describe('9. POS Cash Drawer Ownership & Supervisor Override', () => {
    it('blocks a different cashier (403) unless allowSupervisorOverride is true', async () => {
      const mockTx = {
        posSession: {
          findFirst: vi.fn().mockResolvedValue({
            id: 'sess-1',
            companyId: 'comp-1',
            cashierId: 'cashier-owner',
            status: 'OPEN',
            openingFloat: '50.000',
            sales: [
              {
                status: 'COMPLETED',
                payments: [{ paymentMethod: 'CASH', amount: '25.000' }],
              },
            ],
          }),
          update: vi.fn().mockResolvedValue({
            id: 'sess-1',
            status: 'CLOSED',
          }),
        },
      };

      vi.spyOn(rawPrisma, '$transaction').mockImplementation(async (cb: any) => cb(mockTx));

      await expect(
        PosService.closeSession('comp-1', 'sess-1', 'other-cashier', { closingCash: 75 }, false)
      ).rejects.toMatchObject({ statusCode: 403 });

      const supervisorResult = await PosService.closeSession(
        'comp-1',
        'sess-1',
        'manager-user',
        { closingCash: 75 },
        true
      );
      expect(supervisorResult.status).toBe('CLOSED');
      expect(supervisorResult.expectedCash).toBe(75);
      expect(supervisorResult.isBalanced).toBe(true);
    });
  });

  describe('10. Super-Admin TOTP Auth & Tenant JWT Isolation', () => {
    it('authenticates PlatformAdmin with TOTP and rejects tenant JWTs on /api/v1/admin/*', async () => {
      process.env.JWT_SECRET = 'tenant-jwt-secret-must-be-32-chars-minimum!!';
      process.env.ADMIN_JWT_SECRET = 'admin-isolated-secret-32-chars-minimum!!';
      delete process.env.ADMIN_API_KEY;

      const mfaSecret = authenticator.generateSecret();
      const passwordHash = await bcrypt.hash('BossPass2026!', 4);

      vi.spyOn(rawPrisma.platformAdmin, 'findUnique').mockResolvedValue({
        id: 'admin-1',
        email: 'boss@apex.bh',
        fullName: 'Apex Boss',
        passwordHash,
        isMfaEnabled: true,
        mfaSecret,
        isActive: true,
        lastLoginAt: null,
      } as any);
      vi.spyOn(rawPrisma.platformAdmin, 'update').mockResolvedValue({} as any);

      // Missing TOTP fails
      await expect(
        AdminService.loginAdmin({ email: 'boss@apex.bh', password: 'BossPass2026!' })
      ).rejects.toMatchObject({ statusCode: 401 });

      const code = authenticator.generate(mfaSecret);
      const loginRes = await AdminService.loginAdmin({
        email: 'boss@apex.bh',
        password: 'BossPass2026!',
        totpCode: code,
      });
      expect(loginRes.admin.email).toBe('boss@apex.bh');
      expect(loginRes.token).toBeDefined();

      // Verify tenant token forged for tenant user is rejected on /admin endpoints
      const tenantToken = jwt.sign(
        { userId: 'user-1', companyId: 'comp-1', scope: 'tenant' },
        process.env.JWT_SECRET,
        { expiresIn: '1h' }
      );

      vi.spyOn(AdminService, 'getOverviewMetrics').mockResolvedValue({
        totalTenants: 1,
        activeSubscriptions: 1,
        trialTenants: 0,
        totalUsers: 1,
        totalSalesTransactions: 0,
        platformGrossVolumeBHD: 0,
        estimatedMrrBHD: 49,
        estimatedArrBHD: 588,
        currency: 'BHD',
      });

      const app = await buildApp();
      try {
        const tenantAttempt = await app.inject({
          method: 'GET',
          url: '/api/v1/admin/overview',
          headers: { authorization: `Bearer ${tenantToken}` },
        });
        expect(tenantAttempt.statusCode).toBe(403);

        const adminAllowed = await app.inject({
          method: 'GET',
          url: '/api/v1/admin/overview',
          headers: { authorization: `Bearer ${loginRes.token}` },
        });
        expect(adminAllowed.statusCode).toBe(200);
      } finally {
        await app.close();
      }
    });
  });

  describe('11. Ed25519 Signed Releases & Zero-Interruption 3-Day Critical Lock', () => {
    it('signs and verifies canonical release manifests and blocks tampered payloads', () => {
      const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
      const pubPem = publicKey.export({ type: 'spki', format: 'pem' }).toString();
      const privPem = privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();

      const payload = {
        platform: 'windows',
        version: '1.0.2',
        minRequiredVersion: '1.0.2',
        severity: 'CRITICAL',
        lockAfterUtc: '2026-11-15T00:00:00.000Z',
        downloadUrl: 'https://github.com/apex/releases/ApexSetup-1.0.2.exe',
        sha256: 'a'.repeat(64),
      };

      const sig = signReleaseManifest(payload, privPem);
      expect(verifyReleaseManifest(payload, sig, pubPem)).toBe(true);
      expect(
        verifyReleaseManifest(
          { ...payload, downloadUrl: 'https://evil.example/malware.exe' },
          sig,
          pubPem
        )
      ).toBe(false);
    });

    it('computes mustUpdateNow and enforces HTTP 426 on login/shift-open while never interrupting checkout', async () => {
      const expiredLock = new Date(Date.now() - 60_000);
      const releaseRow = {
        id: 'rel-1',
        platform: 'windows',
        version: '1.1.0',
        minRequiredVersion: '1.1.0',
        severity: 'CRITICAL',
        graceHours: 72,
        lockAfterUtc: expiredLock,
        downloadUrl: 'https://github.com/apex/releases/ApexSetup-1.1.0.exe',
        sha256: 'b'.repeat(64),
        signature: 'mock-sig',
        releaseNotes: 'Security fix',
        isActive: true,
        publishedAt: new Date(Date.now() - 73 * 60 * 60 * 1000),
      };

      vi.spyOn(rawPrisma.appRelease, 'findFirst').mockResolvedValue(releaseRow as any);

      const manifest = await ReleasesService.getLatestManifest('windows', '1.0.0');
      expect(manifest.updateAvailable).toBe(true);
      expect(manifest.mustUpdateNow).toBe(true);
      expect(manifest.serverTimeUtc).toBeDefined();

      process.env.JWT_SECRET = 'tenant-jwt-secret-must-be-32-chars-minimum!!';
      const cashierToken = jwt.sign(
        {
          userId: 'cashier-1',
          companyId: 'comp-1',
          email: 'c@apex.bh',
          roles: ['Cashier'],
          permissions: ['sales.create'],
        },
        process.env.JWT_SECRET,
        { expiresIn: '1h' }
      );
      vi.spyOn(rawPrisma.companyMembership, 'findUnique').mockResolvedValue({
        status: 'ACTIVE',
        expiresAt: null,
        roles: [{ role: { permissions: [{ permission: { key: 'sales.create' } }] } }],
      } as any);

      const app = await buildApp();
      try {
        // 1. Login with outdated desktop client after Day 3 -> 426 CLIENT_UPDATE_REQUIRED
        const loginBlocked = await app.inject({
          method: 'POST',
          url: '/api/v1/auth/login',
          headers: {
            'x-apex-platform': 'windows',
            'x-apex-client-version': '1.0.0',
          },
          payload: { email: 'user@apex.bh', password: 'Password123!' },
        });
        expect(loginBlocked.statusCode).toBe(426);
        expect(loginBlocked.json().code).toBe('CLIENT_UPDATE_REQUIRED');

        // 2. Opening new POS shift with outdated client -> 426 CLIENT_UPDATE_REQUIRED
        const shiftBlocked = await app.inject({
          method: 'POST',
          url: '/api/v1/pos/sessions/open',
          headers: {
            authorization: `Bearer ${cashierToken}`,
            'x-apex-platform': 'windows',
            'x-apex-client-version': '1.0.0',
          },
          payload: { openingFloat: 50 },
        });
        expect(shiftBlocked.statusCode).toBe(426);
        expect(shiftBlocked.json().code).toBe('CLIENT_UPDATE_REQUIRED');

        // 3. Checkout on an ALREADY open shift must NOT be locked by enforceCriticalClientLock
        vi.spyOn(PosService, 'checkout').mockResolvedValue({
          saleId: 'sale-ok',
          saleNumber: 'POS-2026-0001',
          total: 10,
        } as any);
        const checkoutAllowed = await app.inject({
          method: 'POST',
          url: '/api/v1/pos/checkout',
          headers: {
            authorization: `Bearer ${cashierToken}`,
            'x-apex-platform': 'windows',
            'x-apex-client-version': '1.0.0',
          },
          payload: {
            sessionId: '00000000-0000-0000-0000-000000000001',
            items: [{ productId: '00000000-0000-0000-0000-000000000002', quantity: 1 }],
            payments: [{ method: 'CASH', amount: 10 }],
          },
        });
        expect(checkoutAllowed.statusCode).not.toBe(426);
        expect(checkoutAllowed.statusCode).toBe(201);
      } finally {
        await app.close();
      }
    });
  });
});
