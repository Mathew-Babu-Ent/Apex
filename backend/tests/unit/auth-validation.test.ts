import { afterEach, describe, expect, it, vi } from 'vitest';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';
import { SYSTEM_PERMISSIONS } from '../../src/core/constants/bahrain-accounts.constant.js';
import { AuthService } from '../../src/modules/auth/auth.service.js';

describe('Auth Validation & System Permission Bootstrap', () => {
  afterEach(() => {
    vi.restoreAllMocks();
  });

  it('returns 400 VALIDATION_ERROR with actionable Zod message instead of 500 on invalid register payload', async () => {
    const app = await buildApp();
    await app.ready();

    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Test Shop',
        ownerFullName: 'Owner User',
        ownerEmail: 'owner@test.bh',
        ownerPassword: 'short',
      },
    });

    await app.close();

    expect(res.statusCode).toBe(400);
    const body = res.json();
    expect(body.code).toBe('VALIDATION_ERROR');
    expect(body.message).toBe('Password must be at least 8 characters');
  });

  it('seeds missing SYSTEM_PERMISSIONS atomically inside registerCompany before creating Owner role', async () => {
    vi.spyOn(rawPrisma.user, 'findUnique').mockResolvedValueOnce(null);

    const txMock = {
      company: {
        create: vi.fn().mockResolvedValue({
          id: 'comp-1',
          name: 'Apex Cafe',
          currency: 'BHD',
          vatNumber: null,
        }),
      },
      user: {
        create: vi.fn().mockResolvedValue({
          id: 'user-1',
          email: 'owner@apex-cafe.bh',
          fullName: 'Founder',
        }),
      },
      companyMembership: {
        create: vi.fn().mockResolvedValue({ id: 'mem-1' }),
      },
      account: {
        createMany: vi.fn().mockResolvedValue({ count: 20 }),
        findMany: vi.fn().mockResolvedValue([
          { id: 'acc-6090', code: '6090' },
          { id: 'acc-6010', code: '6010' },
        ]),
        updateMany: vi.fn().mockResolvedValue({ count: 1 }),
        update: vi.fn().mockResolvedValue({}),
      },
      accountGroup: {
        findMany: vi.fn().mockResolvedValue([]),
        createMany: vi.fn().mockResolvedValue({ count: 0 }),
        create: vi.fn().mockImplementation(async ({ data }: any) => ({
          id: `grp-${data.code ?? data.name}`,
          ...data,
        })),
      },
      expenseCategory: {
        createMany: vi.fn().mockResolvedValue({ count: 7 }),
      },
      permission: {
        findMany: vi
          .fn()
          .mockResolvedValueOnce([])
          .mockResolvedValueOnce(
            SYSTEM_PERMISSIONS.map((p, idx) => ({ id: `perm-${idx}`, ...p }))
          ),
        createMany: vi.fn().mockResolvedValue({ count: SYSTEM_PERMISSIONS.length }),
      },
      role: {
        create: vi.fn().mockResolvedValue({ id: 'role-1' }),
      },
      membershipRole: {
        create: vi.fn().mockResolvedValue({}),
      },
      documentSequence: {
        createMany: vi.fn().mockResolvedValue({ count: 4 }),
      },
      auditLog: {
        create: vi.fn().mockResolvedValue({}),
      },
    };

    vi.spyOn(rawPrisma, '$transaction').mockImplementationOnce(async (cb: any) => cb(txMock));

    const result = await AuthService.registerCompany({
      companyName: 'Apex Cafe',
      ownerFullName: 'Founder',
      ownerEmail: 'owner@apex-cafe.bh',
      ownerPassword: 'StrongPassword2026!',
    });

    expect(result.company.id).toBe('comp-1');
    expect(result.roles).toEqual(['Owner']);
    expect(result.permissions).toHaveLength(SYSTEM_PERMISSIONS.length);
    expect(txMock.account.createMany).toHaveBeenCalledTimes(1);
    expect(txMock.documentSequence.createMany).toHaveBeenCalledTimes(1);
    expect(txMock.permission.createMany).toHaveBeenCalledWith({
      data: [...SYSTEM_PERMISSIONS],
      skipDuplicates: true,
    });
    expect(txMock.role.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          name: 'Owner',
          permissions: {
            create: expect.arrayContaining([{ permissionId: 'perm-0' }]),
          },
        }),
      })
    );
  });
});
