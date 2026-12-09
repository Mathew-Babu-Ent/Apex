import { afterEach, describe, expect, it, vi } from 'vitest';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('Option A Admin-Provisioned Onboarding & Lockdown', () => {
  const originalFlag = process.env.ALLOW_PUBLIC_REGISTRATION;

  afterEach(() => {
    process.env.ALLOW_PUBLIC_REGISTRATION = originalFlag;
    vi.restoreAllMocks();
  });

  it('blocks public POST /api/v1/auth/register-company with 403 when ALLOW_PUBLIC_REGISTRATION is not true', async () => {
    delete process.env.ALLOW_PUBLIC_REGISTRATION;
    const app = await buildApp();
    await app.ready();

    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Unauthorized Cafe',
        ownerFullName: 'Random User',
        ownerEmail: 'random@example.bh',
        ownerPassword: 'Password123!',
      },
    });

    await app.close();

    expect(res.statusCode).toBe(403);
    expect(res.json().message).toContain('Public company registration is disabled');
  });

  it('accepts valid POST /api/v1/public/onboarding-requests and returns referenceCode', async () => {
    const createSpy = vi.spyOn(rawPrisma.onboardingRequest, 'create').mockResolvedValueOnce({
      id: '11111111-1111-4111-8111-111111111111',
      referenceCode: 'REQ-2026-ABCDEF',
      status: 'PENDING',
      planId: 'plan_growth',
      billingCycle: 'MONTHLY',
      createdAt: new Date('2026-12-07T10:00:00Z'),
    } as never);

    const app = await buildApp();
    await app.ready();

    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/public/onboarding-requests',
      payload: {
        companyName: 'Manama Roasters W.L.L.',
        crNumber: '109283-1',
        contactName: 'Tariq Al-Mansoor',
        email: 'tariq@manama-roasters.bh',
        phone: '+973 39123456',
        planId: 'plan_growth',
        billingCycle: 'MONTHLY',
      },
    });

    await app.close();

    expect(res.statusCode).toBe(201);
    expect(createSpy).toHaveBeenCalledTimes(1);
    expect(res.json().request.referenceCode).toBe('REQ-2026-ABCDEF');
    expect(res.json().request.status).toBe('PENDING');
  });

  it('rejects unauthenticated POST /api/v1/admin/tenants (fail-closed Platform Admin guard)', async () => {
    const app = await buildApp();
    await app.ready();

    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/admin/tenants',
      payload: {
        companyName: 'Bypassed Shop',
        ownerEmail: 'attacker@example.com',
      },
    });

    await app.close();

    expect([401, 503]).toContain(res.statusCode);
  });
});
