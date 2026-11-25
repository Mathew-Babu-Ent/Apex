import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';
import { parseStatementContent } from '../../src/modules/reconciliation/statement-parser.js';

describe.sequential('Phase 5: Bank Reconciliation Engine (CSV/OFX + GL 1020 Match + Security)', () => {
  let app: FastifyInstance;

  let ownerTokenA = '';
  let cashierTokenA = '';
  let companyAId = '';
  let ownerAUserId = '';
  let cashierAUserId = '';
  let bankAccountAId = '';

  let ownerTokenB = '';
  let companyBId = '';
  let ownerBUserId = '';
  let bankAccountBId = '';

  let recId = '';

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    app = await buildApp();
    await app.ready();

    const regA = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Apex Phase5 Banking WLL',
        ownerFullName: 'Owner A',
        ownerEmail: `p5.ownerA.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const bodyA = regA.json();
    ownerTokenA = bodyA.token;
    companyAId = bodyA.company.id;
    ownerAUserId = bodyA.user.id;

    const cashierRole = await rawPrisma.role.findFirstOrThrow({
      where: { companyId: companyAId, name: 'Cashier' },
    });
    const invRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/invite',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { email: `p5.cashier.${Date.now()}@apex-test.bh`, roleId: cashierRole.id },
    });
    const accRes = await app.inject({
      method: 'POST',
      url: '/api/v1/members/accept-invite',
      payload: {
        token: invRes.json().token,
        fullName: 'Cashier A',
        password: 'Apex2026Secure!',
      },
    });
    cashierTokenA = accRes.json().token;
    cashierAUserId = accRes.json().user.id;

    const regB = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: 'Tenant B Adversary Bank WLL',
        ownerFullName: 'Owner B',
        ownerEmail: `p5.ownerB.${Date.now()}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    const bodyB = regB.json();
    ownerTokenB = bodyB.token;
    companyBId = bodyB.company.id;
    ownerBUserId = bodyB.user.id;

    const bankA = await rawPrisma.account.findUniqueOrThrow({
      where: { companyId_code: { companyId: companyAId, code: '1020' } },
    });
    const bankB = await rawPrisma.account.findUniqueOrThrow({
      where: { companyId_code: { companyId: companyBId, code: '1020' } },
    });
    bankAccountAId = bankA.id;
    bankAccountBId = bankB.id;

    // Seed two real Bank 1020 GL movements for Tenant A using manual journal entries:
    // +500.000 deposit from Cash, and -125.500 bank fee/transfer -> net 1020 balance = 374.500 BHD
    const todayIso = new Date().toISOString().split('T')[0];

    const je1 = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/journals/manual',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        transactionDate: todayIso,
        description: 'Capital injection deposit into NBB Bank',
        lines: [
          { accountCode: '1020', debit: 500.0, credit: 0, description: 'NBB Deposit REF-101' },
          { accountCode: '1010', debit: 0, credit: 500.0, description: 'Cash funding' },
        ],
      },
    });
    expect(je1.statusCode).toBe(201);

    const je2 = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/journals/manual',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        transactionDate: todayIso,
        description: 'Bank wire withdrawal for POS terminal rent',
        lines: [
          { accountCode: '1010', debit: 125.5, credit: 0, description: 'Drawer replenish' },
          { accountCode: '1020', debit: 0, credit: 125.5, description: 'Wire REF-202' },
        ],
      },
    });
    expect(je2.statusCode).toBe(201);
  });

  afterAll(async () => {
    try {
      await rawPrisma.bankReconciliation.deleteMany({
        where: { companyId: { in: [companyAId, companyBId].filter(Boolean) } },
      });
      await rawPrisma.journalEntry.deleteMany({
        where: { companyId: { in: [companyAId, companyBId].filter(Boolean) } },
      });
      await rawPrisma.company.deleteMany({
        where: { id: { in: [companyAId, companyBId].filter(Boolean) } },
      });
      await rawPrisma.user.deleteMany({
        where: { id: { in: [ownerAUserId, cashierAUserId, ownerBUserId].filter(Boolean) } },
      });
    } catch {
      // Ignore cleanup errors on partial setup
    }
    await app.close();
  });

  it('Parses CSV (signed & split columns) and OFX statements while enforcing 1,000-row DoS cap', () => {
    const csvSplit = [
      'Date,Reference,Description,Withdrawal,Deposit',
      '2026-11-25,REF-101,"NBB Cash Deposit, Branch 1",,500.000',
      '2026-11-25,REF-202,POS Terminal Fee,125.500,',
    ].join('\n');

    const parsedCsv = parseStatementContent(csvSplit, 'CSV');
    expect(parsedCsv).toHaveLength(2);
    expect(parsedCsv[0].amount.toNumber()).toBe(500);
    expect(parsedCsv[0].description).toBe('NBB Cash Deposit, Branch 1');
    expect(parsedCsv[1].amount.toNumber()).toBe(-125.5);

    const ofxSample = `
      <OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><BANKTRANLIST>
      <STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20261125<TRNAMT>500.000<FITID>FIT-101<NAME>NBB Deposit</STMTTRN>
      <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261125<TRNAMT>-125.500<FITID>FIT-202<MEMO>Terminal Fee</STMTTRN>
      </BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>
    `;
    const parsedOfx = parseStatementContent(ofxSample, 'AUTO');
    expect(parsedOfx).toHaveLength(2);
    expect(parsedOfx[0].reference).toBe('FIT-101');
    expect(parsedOfx[1].amount.toNumber()).toBe(-125.5);

    const hugeCsv = ['Date,Amount', ...Array.from({ length: 1001 }, () => '2026-11-25,1.000')].join('\n');
    expect(() => parseStatementContent(hugeCsv, 'CSV')).toThrow(/maximum limit of 1000/i);
  });

  it('Enforces RBAC on Cashier and rejects cross-tenant bank account injection', async () => {
    const todayIso = new Date().toISOString().split('T')[0];

    const cashierCreate = await app.inject({
      method: 'POST',
      url: '/api/v1/reconciliations',
      headers: { authorization: `Bearer ${cashierTokenA}` },
      payload: {
        statementDate: todayIso,
        statementBalance: 374.5,
      },
    });
    expect(cashierCreate.statusCode).toBe(403);

    const idorCreate = await app.inject({
      method: 'POST',
      url: '/api/v1/reconciliations',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        bankAccountId: bankAccountBId,
        statementDate: todayIso,
        statementBalance: 374.5,
      },
    });
    expect([403, 404]).toContain(idorCreate.statusCode);
  });

  it('Creates reconciliation, auto-matches CSV lines, blocks out-of-balance/mismatch, and locks when balanced', async () => {
    const todayIso = new Date().toISOString().split('T')[0];

    // Intentionally start with wrong statementBalance (400.000 instead of 374.500) to verify Out of Balance guard
    const csv = [
      'Transaction Date,Reference,Description,Amount',
      `${todayIso},REF-101,NBB Deposit,500.000`,
      `${todayIso},REF-202,Wire fee,-125.500`,
    ].join('\n');

    const createRes = await app.inject({
      method: 'POST',
      url: '/api/v1/reconciliations',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        bankAccountId: bankAccountAId,
        statementDate: todayIso,
        statementBalance: 400.0,
        rawStatement: csv,
        format: 'CSV',
        autoMatch: true,
      },
    });
    expect(createRes.statusCode).toBe(201);
    const created = createRes.json();
    recId = created.reconciliation.id;
    expect(created.reconciliation.reconciliationNumber).toMatch(/^BR-\d{4}-\d{4}$/);
    expect(Number(created.reconciliation.ledgerBalance)).toBeCloseTo(374.5, 3);
    expect(Number(created.reconciliation.difference)).toBeCloseTo(25.5, 3);

    // Auto-match should have matched both statement lines 1-to-1
    expect(created.reconciliation.lines).toHaveLength(2);
    expect(created.reconciliation.lines.every((l: any) => l.isMatched === true)).toBe(true);
    expect(created.unmatchedBookLines).toHaveLength(0);

    // Cross-tenant IDOR GET check
    const idorGet = await app.inject({
      method: 'GET',
      url: `/api/v1/reconciliations/${recId}`,
      headers: { authorization: `Bearer ${ownerTokenB}` },
    });
    expect(idorGet.statusCode).toBe(404);

    // Out-of-balance completion must fail (statement 400.000 vs ledger 374.500)
    const failComplete = await app.inject({
      method: 'POST',
      url: `/api/v1/reconciliations/${recId}/complete`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {},
    });
    expect(failComplete.statusCode).toBe(400);
    expect(failComplete.json().message).toContain('Out of Balance');

    // Manual unmatch line 0 and verify Amount Mismatch guard when matching line 0 (+500) to line 1's GL (-125.5)
    const line0 = created.reconciliation.lines[0];
    const line1JournalId = created.reconciliation.lines[1].journalLineId;

    const unmatchRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/reconciliations/${recId}/lines/${line0.id}/match`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { journalLineId: null },
    });
    expect(unmatchRes.statusCode).toBe(200);
    expect(unmatchRes.json().unmatchedBookLines).toHaveLength(1);

    // Duplicate match attempt against already-used GL line -> 409 Conflict
    const dupRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/reconciliations/${recId}/lines/${line0.id}/match`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { journalLineId: line1JournalId },
    });
    expect(dupRes.statusCode).toBe(409);

    // Also create a properly balanced reconciliation (374.500) and delete the out-of-balance draft
    const delDraft = await app.inject({
      method: 'DELETE',
      url: `/api/v1/reconciliations/${recId}`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
    });
    expect(delDraft.statusCode).toBe(200);

    const balancedCreate = await app.inject({
      method: 'POST',
      url: '/api/v1/reconciliations',
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: {
        bankAccountId: bankAccountAId,
        statementDate: todayIso,
        statementBalance: 374.5,
        rawStatement: csv,
        format: 'CSV',
        autoMatch: true,
      },
    });
    expect(balancedCreate.statusCode).toBe(201);
    const balRecId = balancedCreate.json().reconciliation.id;
    expect(Number(balancedCreate.json().reconciliation.difference)).toBe(0);

    const completeOk = await app.inject({
      method: 'POST',
      url: `/api/v1/reconciliations/${balRecId}/complete`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
      payload: { notes: 'November NBB statement reconciled cleanly.' },
    });
    expect(completeOk.statusCode).toBe(200);
    expect(completeOk.json().reconciliation.status).toBe('COMPLETED');

    // Completed reconciliations cannot be deleted or modified
    const deleteLocked = await app.inject({
      method: 'DELETE',
      url: `/api/v1/reconciliations/${balRecId}`,
      headers: { authorization: `Bearer ${ownerTokenA}` },
    });
    expect(deleteLocked.statusCode).toBe(409);
  });
});
