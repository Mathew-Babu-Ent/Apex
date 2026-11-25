import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe.sequential('Security Hardening Regression Tests (SEC-01, SEC-02, SEC-04)', () => {
  let app: FastifyInstance;
  let ownerToken = '';
  let cashierToken = '';
  let companyId = '';
  let ownerUserId = '';
  let cashierUserId = '';
  const adminApiKey = 'test-super-admin-ci-key-2026-secure';

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    process.env.ADMIN_API_KEY = adminApiKey;
    app = await buildApp();
    await app.ready();

    const reg = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Apex Security Hardening WLL',
        ownerFullName: 'Security Owner',
        ownerEmail: `sec.owner.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const regJson = reg.json();
    ownerToken = regJson.token;
    companyId = regJson.company.id;
    ownerUserId = regJson.user.id;

    const cashierRole = await rawPrisma.role.findFirstOrThrow({
      where: { companyId, name: 'Cashier' },
    });
    const invRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: { email: `sec.cashier.${Date.now()}@apex-test.bh`, roleId: cashierRole.id },
    });
    const accRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: invRes.json().token,
        fullName: 'Cashier Sec',
        password: 'Apex2026Secure!',
      },
    });
    cashierToken = accRes.json().token;
    cashierUserId = accRes.json().user.id;
  });

  afterAll(async () => {
    delete process.env.ENFORCE_TOS_GUARD;
    try {
      await rawPrisma.termsAcceptanceLog.deleteMany({
        where: { userId: { in: [ownerUserId, cashierUserId].filter(Boolean) } },
      });
      await rawPrisma.company.deleteMany({ where: { id: companyId } });
      await rawPrisma.user.deleteMany({
        where: { id: { in: [ownerUserId, cashierUserId].filter(Boolean) } },
      });
    } catch {
      // Ignore cleanup failures
    }
    await app.close();
  });

  it('SEC-01: Blocks Cashier from pushing privileged EXPENSE/PRODUCT/STOCK_MOVEMENT mutations via /sync/push', async () => {
    for (const entityType of ['EXPENSE', 'PRODUCT', 'STOCK_MOVEMENT']) {
      const res = await app.inject({
        method: 'POST',
        url: '/api/v1/sync/push',
        headers: { authorization: `Bearer ${cashierToken}` },
        payload: {
          mutations: [
            {
              id: `00000000-0000-4000-8000-${entityType === 'EXPENSE' ? '000000000001' : entityType === 'PRODUCT' ? '000000000002' : '000000000003'}`,
              entityType,
              action: 'CREATE',
              entityId: 'offline-id-1',
              payload: { dummy: true },
              clientTimestamp: new Date().toISOString(),
            },
          ],
        },
      });
      expect(res.statusCode).toBe(403);
      expect(res.json().message).toContain('Sync denied');
    }
  });

  it('SEC-02: Enforces backend Terms of Service gate (403 TERMS_ACCEPTANCE_REQUIRED) until accepted', async () => {
    process.env.ENFORCE_TOS_GUARD = 'true';

    const blockedRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${ownerToken}` },
    });
    expect(blockedRes.statusCode).toBe(403);
    expect(blockedRes.json().code).toBe('TERMS_ACCEPTANCE_REQUIRED');

    const acceptRes = await app.inject({
      method: 'POST',
      url: '/api/v1/legal/terms/accept',
      headers: { authorization: `Bearer ${ownerToken}` },
      payload: { version: '1.0.0' },
    });
    expect(acceptRes.statusCode).toBe(200);

    const okRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${ownerToken}` },
    });
    expect(okRes.statusCode).toBe(200);

    delete process.env.ENFORCE_TOS_GUARD;
  });

  it('SEC-04: Persists tenant suspension and blocks existing JWTs until reactivated', async () => {
    const suspendRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/admin/tenants/${companyId}/status`,
      headers: { 'x-admin-api-key': adminApiKey },
      payload: { status: 'SUSPENDED', reason: 'Security test lockout' },
    });
    expect(suspendRes.statusCode).toBe(200);
    expect(suspendRes.json().result.status).toBe('SUSPENDED');

    const blockedRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${ownerToken}` },
    });
    expect(blockedRes.statusCode).toBe(403);
    expect(blockedRes.json().code).toBe('COMPANY_SUSPENDED');

    const reactivateRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/admin/tenants/${companyId}/status`,
      headers: { 'x-admin-api-key': adminApiKey },
      payload: { status: 'ACTIVE', reason: 'Security test restored' },
    });
    expect(reactivateRes.statusCode).toBe(200);

    const restoredRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/accounts',
      headers: { authorization: `Bearer ${ownerToken}` },
    });
    expect(restoredRes.statusCode).toBe(200);
  });
});
