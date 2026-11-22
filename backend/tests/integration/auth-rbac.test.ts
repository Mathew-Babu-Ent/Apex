import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe('Phase 3: Auth, JIT Memberships & RBAC Integration Tests', () => {
  let app: FastifyInstance;
  let companyId = '';
  let extraCompanyId = '';
  const ownerEmail = `owner.rbac.${Date.now()}@apex-test.bh`;
  const cashierEmail = `cashier.rbac.${Date.now()}@apex-test.bh`;
  const testPassword = 'Apex2026Secure!';
  let ownerToken: string;
  let cashierToken: string;
  let expiredToken: string;
  const createdUserIds: string[] = [];

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    app = await buildApp();
    await app.ready();

    // Register isolated tenant & owner cleanly (zero dependency on demo seed rows)
    const regRes = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Apex RBAC Test WLL',
        ownerFullName: 'RBAC Test Owner',
        ownerEmail,
        ownerPassword: testPassword,
      },
    });
    const regBody = regRes.json();
    companyId = regBody.company.id;
    createdUserIds.push(regBody.user.id);

    const cashierRole = await rawPrisma.role.findFirstOrThrow({
      where: { companyId, name: 'Cashier' },
    });
    const invRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: { authorization: `Bearer ${regBody.token}` },
      payload: { email: cashierEmail, roleId: cashierRole.id },
    });
    const accRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: invRes.json().token,
        fullName: 'RBAC Test Cashier',
        password: testPassword,
      },
    });
    createdUserIds.push(accRes.json().user.id);
  });

  afterAll(async () => {
    for (const cid of [companyId, extraCompanyId].filter(Boolean)) {
      await rawPrisma.auditLog.deleteMany({ where: { companyId: cid } });
      await rawPrisma.company.deleteMany({ where: { id: cid } });
    }
    if (createdUserIds.length > 0) {
      await rawPrisma.user.deleteMany({ where: { id: { in: createdUserIds } } });
    }
    await app.close();
    await rawPrisma.$disconnect();
  });

  it('1. Owner can log in and receives JWT token with all permissions', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: {
        email: ownerEmail,
        password: testPassword,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.token).toBeDefined();
    expect(body.user.email).toBe(ownerEmail);
    expect(body.roles).toContain('Owner');
    expect(body.permissions).toContain('company.roles');
    expect(body.permissions).toContain('sales.create');
    expect(body.permissions).toContain('accounting.reports.view');
    ownerToken = body.token;
  });

  it('2. Cashier can log in and receives restricted permissions', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/login',
      payload: {
        email: cashierEmail,
        password: testPassword,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.token).toBeDefined();
    expect(body.roles).toContain('Cashier');
    expect(body.permissions).toContain('sales.create');
    expect(body.permissions).not.toContain('company.roles'); // Cashier cannot manage roles
    expect(body.permissions).not.toContain('accounting.journal.post'); // Cashier cannot post journal entries
    cashierToken = body.token;
  });

  it('3. Protected endpoint GET /api/v1/auth/me returns current context for authenticated user', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/auth/me',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.context.email).toBe(ownerEmail);
    expect(body.context.companyId).toBeDefined();
  });

  it('4. RBAC Guard blocks Cashier from creating a role (Forbidden 403)', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/roles',
      headers: {
        authorization: `Bearer ${cashierToken}`,
      },
      payload: {
        name: 'Unauthorized Role',
      },
    });

    expect(res.statusCode).toBe(403);
    const body = res.json();
    expect(body.message).toContain('Access denied');
  });

  it('5. RBAC Guard allows Owner to create a custom Discord-style role', async () => {
    const roleName = `Shift Lead ${Date.now()}`;
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/roles',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
      payload: {
        name: roleName,
        description: 'Store supervisor',
        colorHex: 0xf59e0b,
        priority: 40,
        permissionKeys: ['sales.view', 'sales.create', 'sales.cancel'],
      },
    });

    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.role.name).toBe(roleName);
    expect(body.role.permissionKeys).toEqual(
      expect.arrayContaining(['sales.view', 'sales.create', 'sales.cancel'])
    );
    expect(body.role.permissionKeys.length).toBe(3);
  });

  it('6. JIT Expired Access: User with expired membership is blocked with 403 Forbidden', async () => {
    // Create an expired membership directly in the database
    const expiredUser = await rawPrisma.user.upsert({
      where: { email: 'temp.auditor@expired.bh' },
      update: {},
      create: {
        email: 'temp.auditor@expired.bh',
        fullName: 'Past Contractor',
        passwordHash: 'dummy',
      },
    });

    createdUserIds.push(expiredUser.id);
    const yesterday = new Date();
    yesterday.setDate(yesterday.getDate() - 1); // Expired yesterday!

    await rawPrisma.companyMembership.upsert({
      where: { companyId_userId: { companyId, userId: expiredUser.id } },
      update: { expiresAt: yesterday },
      create: {
        companyId,
        userId: expiredUser.id,
        status: 'ACTIVE',
        expiresAt: yesterday,
      },
    });

    // Sign a token for this expired user
    expiredToken = app.jwt.sign({
      userId: expiredUser.id,
      email: expiredUser.email,
      companyId,
    });

    // Attempt to access protected endpoint
    const res = await app.inject({
      method: 'GET',
      url: '/api/v1/auth/me',
      headers: {
        authorization: `Bearer ${expiredToken}`,
      },
    });

    expect(res.statusCode).toBe(403);
    const body = res.json();
    expect(body.message).toContain('temporary access to this company expired');
  });

  it('7. Register new company creates tenant, user, default accounts and roles', async () => {
    const randomEmail = `founder_${Date.now()}@seef-cafe.bh`;
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Seef Specialty Coffee W.L.L.',
        legalName: 'Seef Specialty Coffee W.L.L.',
        crNumber: '998877-1',
        vatNumber: '200099887700002',
        ownerFullName: 'Reem Al-Khalifa',
        ownerEmail: randomEmail,
        ownerPassword: 'SeefPassword2026!',
        ownerPhone: '+973 38001122',
      },
    });

    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.company.name).toBe('Seef Specialty Coffee W.L.L.');
    expect(body.token).toBeDefined();
    extraCompanyId = body.company.id;
    createdUserIds.push(body.user.id);

    // Verify standard accounts were created for the new company
    const newAccounts = await rawPrisma.account.findMany({
      where: { companyId: body.company.id },
    });
    expect(newAccounts.length).toBeGreaterThanOrEqual(15);
  });

  it('8. Owner can invite a new staff member and staff can accept the invite', async () => {
    // 1. Owner invites an employee
    const inviteEmail = `barista_${Date.now()}@apex.bh`;
    const cashierRole = await rawPrisma.role.findFirstOrThrow({
      where: { companyId, name: 'Cashier' },
    });

    const inviteRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
      payload: {
        email: inviteEmail,
        roleId: cashierRole.id,
        validDays: 30, // 30-day JIT seasonal worker
      },
    });

    expect(inviteRes.statusCode).toBe(201);
    const inviteBody = inviteRes.json();
    expect(inviteBody.token).toBeDefined();
    expect(inviteBody.email).toBe(inviteEmail);

    // 2. Employee accepts the invite
    const acceptRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: inviteBody.token,
        fullName: 'Ali Al-Bahrani',
        password: 'BaristaPassword2026!',
        phone: '+973 39998877',
      },
    });

    expect(acceptRes.statusCode).toBe(201);
    const acceptBody = acceptRes.json();
    expect(acceptBody.token).toBeDefined();
    expect(acceptBody.user.fullName).toBe('Ali Al-Bahrani');
    expect(acceptBody.role).toBe('Cashier');
    if (acceptBody.user?.id) createdUserIds.push(acceptBody.user.id);
  });

  it('9. Active user can refresh session token via POST /api/v1/auth/refresh', async () => {
    const res = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/refresh',
      headers: {
        authorization: `Bearer ${ownerToken}`,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.token).toBeDefined();
    expect(typeof body.token).toBe('string');
    expect(body.context.email).toBe(ownerEmail);
    expect(body.context.companyId).toBe(companyId);
  });
});
