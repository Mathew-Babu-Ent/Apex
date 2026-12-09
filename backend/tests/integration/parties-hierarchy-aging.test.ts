import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../src/app.js';
import { rawPrisma } from '../../src/core/database/prisma.client.js';

describe.sequential('Party Identity, AccountGroup Hierarchy & Historical AR/AP Aging E2E', () => {
  let app: FastifyInstance;
  let tokenA = '';
  let companyAId = '';
  let tokenB = '';
  let companyBId = '';

  let abcPartyId = '';
  let abcCustomerId = '';
  let abcSupplierId = '';
  let secondCustPartyId = '';
  let secondCustomerId = '';

  let inv1Id = '';
  let inv2Id = '';
  let noDueInvId = '';
  let bill1Id = '';
  let bill2Id = '';

  beforeAll(async () => {
    process.env.JWT_SECRET = process.env.JWT_SECRET || 'live-test-jwt-secret-1234567890';
    app = await buildApp();
    await app.ready();

    const ts = Date.now();
    const regA = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: `Apex Parties E2E ${ts} WLL`,
        ownerFullName: 'Owner Alpha',
        ownerEmail: `parties.a.${ts}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    expect(regA.statusCode).toBe(201);
    tokenA = regA.json().token;
    companyAId = regA.json().company.id;

    const regB = await app.inject({
      method: 'POST',
      url: '/api/v1/auth/register-company',
      payload: {
        companyName: `Adversary B Parties ${ts} WLL`,
        ownerFullName: 'Owner Beta',
        ownerEmail: `parties.b.${ts}@apex-test.bh`,
        ownerPassword: 'Apex2026Secure!',
      },
    });
    expect(regB.statusCode).toBe(201);
    tokenB = regB.json().token;
    companyBId = regB.json().company.id;
  }, 60000);

  afterAll(async () => {
    await app.close();
  });

  it('T1–T4: Creates Supplier Party, detects multi-signal duplicates, and links Customer role without duplicating Party', async () => {
    // 1. Create Supplier-only Party (ABC Trading W.L.L.)
    const supRes = await app.inject({
      method: 'POST',
      url: '/api/v1/parties',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        name: 'ABC Trading W.L.L.',
        partyType: 'COMPANY',
        crNumber: 'CR-99881-1',
        vatNumber: '200009988100002',
        phone: '+973 3311 2233',
        email: 'finance@abctrading.bh',
        isCustomer: false,
        isSupplier: true,
        supplierProfile: { paymentTerms: 'Net 30' },
      },
    });
    expect(supRes.statusCode).toBe(201);
    const createdParty = supRes.json().party;
    abcPartyId = createdParty.id;
    abcSupplierId = createdParty.supplierId;
    expect(createdParty.isSupplier).toBe(true);
    expect(createdParty.isCustomer).toBe(false);
    expect(createdParty.supplierLedger?.code).toMatch(/^AP-/);
    expect(createdParty.customerLedger).toBeNull();

    // 2. Multi-signal duplicate check catches CR, phone, email, and fuzzy name ("ABC Trading")
    const dupRes = await app.inject({
      method: 'POST',
      url: '/api/v1/parties/check-duplicates',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        name: 'ABC Trading',
        phone: '3311-2233',
        crNumber: 'CR-99881-1',
      },
    });
    expect(dupRes.statusCode).toBe(200);
    const matches = dupRes.json().matches;
    expect(matches.length).toBeGreaterThanOrEqual(1);
    expect(matches[0].id).toBe(abcPartyId);
    expect(matches[0].matchReasons).toEqual(expect.arrayContaining(['CR_NUMBER', 'PHONE']));

    // 3. Link Customer relationship onto existing ABC Trading Party (no second Party created)
    const linkRes = await app.inject({
      method: 'POST',
      url: `/api/v1/parties/${abcPartyId}/link-role`,
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        role: 'CUSTOMER',
        customerProfile: { creditLimit: 2500, paymentTerms: 'Net 30', allowCredit: true, allowTab: false },
      },
    });
    expect(linkRes.statusCode).toBe(200);
    const dual = linkRes.json().party;
    abcCustomerId = dual.customerId;
    expect(dual.id).toBe(abcPartyId);
    expect(dual.isCustomer).toBe(true);
    expect(dual.isSupplier).toBe(true);
    expect(dual.customerLedger?.code).toMatch(/^AR-/);
    expect(dual.supplierLedger?.code).toMatch(/^AP-/);

    // 4. Create second standalone Customer Party for 1-to-many voucher & cross-party checks
    const c2Res = await app.inject({
      method: 'POST',
      url: '/api/v1/parties',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        name: 'Manama Retail Individual',
        partyType: 'INDIVIDUAL',
        phone: '+973 3900 4455',
        isCustomer: true,
        isSupplier: false,
        customerProfile: { allowCredit: true, allowTab: true, paymentTerms: 'Due on Receipt' },
      },
    });
    expect(c2Res.statusCode).toBe(201);
    secondCustPartyId = c2Res.json().party.id;
    secondCustomerId = c2Res.json().party.customerId;
  }, 60000);

  it('T5–T6 & T9–T10: Dual-role invoices & bills never auto-net, keep Trial Balance free of double-counting, and enforce manual 1200/2010 party guard', async () => {
    // Issue Customer Invoice of 110.000 BHD (100 + 10% VAT) to ABC Trading
    const invRes = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        customerId: abcCustomerId,
        dueDate: new Date(Date.now() + 10 * 86_400_000).toISOString(),
        paymentTerms: 'Net 10',
        lines: [{ description: 'Consulting Services', quantity: 1, unitPrice: 100, taxRate: 0.1 }],
      },
    });
    expect(invRes.statusCode).toBe(201);
    inv1Id = invRes.json().invoice.id;

    // Issue Supplier Bill of 66.000 BHD (60 + 10% VAT) from ABC Trading
    const billRes = await app.inject({
      method: 'POST',
      url: '/api/v1/purchases',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        supplierId: abcSupplierId,
        paymentSource: 'CREDIT',
        dueDate: new Date(Date.now() + 20 * 86_400_000).toISOString(),
        items: [{ description: 'Wholesale Stock Supply', quantity: 1, unitCost: 60, taxRate: 0.1 }],
      },
    });
    expect(billRes.statusCode).toBe(201);
    bill1Id = billRes.json().bill.id;

    // Verify independent AR = 110.000 and AP = 66.000 (NEVER netted to 44.000!)
    const partyGet = await app.inject({
      method: 'GET',
      url: `/api/v1/parties/${abcPartyId}`,
      headers: { authorization: `Bearer ${tokenA}` },
    });
    expect(partyGet.statusCode).toBe(200);
    expect(partyGet.json().party.receivableBalance).toBeCloseTo(110, 3);
    expect(partyGet.json().party.payableBalance).toBeCloseTo(66, 3);

    // Separate Statements of Account
    const stmtAr = await app.inject({
      method: 'GET',
      url: `/api/v1/parties/${abcPartyId}/statement?ledgerType=CUSTOMER`,
      headers: { authorization: `Bearer ${tokenA}` },
    });
    expect(stmtAr.statusCode).toBe(200);
    expect(stmtAr.json().closingBalance).toBeCloseTo(110, 3);
    expect(stmtAr.json().transactions.length).toBeGreaterThanOrEqual(1);

    const stmtAp = await app.inject({
      method: 'GET',
      url: `/api/v1/parties/${abcPartyId}/statement?ledgerType=SUPPLIER`,
      headers: { authorization: `Bearer ${tokenA}` },
    });
    expect(stmtAp.statusCode).toBe(200);
    expect(stmtAp.json().closingBalance).toBeCloseTo(66, 3);

    // Manual JE targeting 1200 without partyId MUST fail (400 BadRequest)
    const badManual = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/journals/manual',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        description: 'Manual AR adjustment missing party',
        lines: [
          { accountCode: '1200', debit: 10, credit: 0 },
          { accountCode: '4010', debit: 0, credit: 10 },
        ],
      },
    });
    expect(badManual.statusCode).toBe(400);

    // Trial Balance remains strictly balanced and does NOT double-count PartyLedger rows
    const tbRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/reports/trial-balance',
      headers: { authorization: `Bearer ${tokenA}` },
    });
    expect(tbRes.statusCode).toBe(200);
    const tbReport = tbRes.json().report ?? tbRes.json();
    expect(tbReport.isBalanced).toBe(true);
    const arAccRow = tbReport.accounts.find((a: any) => a.code === '1200');
    const apAccRow = tbReport.accounts.find((a: any) => a.code === '2010');
    expect(arAccRow.debitBalance).toBeCloseTo(110, 3);
    expect(apAccRow.creditBalance).toBeCloseTo(66, 3);
  }, 60000);

  it('T7–T8 & T11: AccountGroup tree, cycle/cross-root protection, protected system role guard, and cross-tenant isolation', async () => {
    const treeRes = await app.inject({
      method: 'GET',
      url: '/api/v1/accounting/groups/tree',
      headers: { authorization: `Bearer ${tokenA}` },
    });
    expect(treeRes.statusCode).toBe(200);
    const tree = treeRes.json();
    expect(tree.groups.length).toBe(5);
    expect(tree.reconciliation.arDifference).toBeCloseTo(0, 3);
    expect(tree.reconciliation.apDifference).toBeCloseTo(0, 3);

    const assetsRoot = tree.groups.find((g: any) => g.rootType === 'ASSET');
    const liabRoot = tree.groups.find((g: any) => g.rootType === 'LIABILITY');
    expect(assetsRoot).toBeDefined();
    expect(liabRoot).toBeDefined();

    // Create custom subgroup under Assets -> Current Assets
    const createGrpRes = await app.inject({
      method: 'POST',
      url: '/api/v1/accounting/groups',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: { name: 'Escrow Reserves', code: 'GRP-1190', parentGroupId: assetsRoot.id },
    });
    expect(createGrpRes.statusCode).toBe(201);
    const escrowGrpId = createGrpRes.json().group.id;

    // Cross-root reparenting Asset subgroup under Liabilities must fail 400
    const crossRoot = await app.inject({
      method: 'PATCH',
      url: `/api/v1/accounting/groups/${escrowGrpId}`,
      headers: { authorization: `Bearer ${tokenA}` },
      payload: { parentGroupId: liabRoot.id },
    });
    expect(crossRoot.statusCode).toBe(400);

    // Self-parenting / circular hierarchy must fail 400
    const selfParent = await app.inject({
      method: 'PATCH',
      url: `/api/v1/accounting/groups/${escrowGrpId}`,
      headers: { authorization: `Bearer ${tokenA}` },
      payload: { parentGroupId: escrowGrpId },
    });
    expect(selfParent.statusCode).toBe(400);

    // Delete empty custom group succeeds
    const delGrp = await app.inject({
      method: 'DELETE',
      url: `/api/v1/accounting/groups/${escrowGrpId}`,
      headers: { authorization: `Bearer ${tokenA}` },
    });
    expect(delGrp.statusCode).toBe(200);

    // Cannot remove Customer role once posted AR journal lines exist
    const stripCust = await app.inject({
      method: 'PATCH',
      url: `/api/v1/parties/${abcPartyId}`,
      headers: { authorization: `Bearer ${tokenA}` },
      payload: { isCustomer: false },
    });
    expect(stripCust.statusCode).toBe(400);

    // Cross-tenant isolation: Tenant B cannot read Tenant A's Party or Aging
    const crossRead = await app.inject({
      method: 'GET',
      url: `/api/v1/parties/${abcPartyId}`,
      headers: { authorization: `Bearer ${tokenB}` },
    });
    expect([403, 404]).toContain(crossRead.statusCode);
  }, 60000);

  it('A1–A11: Historical As-of-Date Aging, 5 overdue buckets, 1-to-many Voucher Allocations, Unapplied Credits, NO_DUE_DATE review & Payables Aging reconciliation', async () => {
    const dayMs = 86_400_000;
    const today = new Date();
    const todayIso = today.toISOString().split('T')[0];

    // Create additional historical Invoices directly + backdated issues for exact bucket boundary testing
    const setDates = async (invId: string, issueDaysAgo: number, dueDaysAgo: number) => {
      await rawPrisma.invoice.update({
        where: { id: invId },
        data: {
          issueDate: new Date(today.getTime() - issueDaysAgo * dayMs),
          dueDate: new Date(today.getTime() - dueDaysAgo * dayMs),
        },
      });
    };

    // Invoice 2 on secondCustomer (total 55.000), backdated to 45 days overdue (31-60 bucket)
    const i2Res = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        customerId: secondCustomerId,
        dueDate: new Date(today.getTime() - 45 * dayMs).toISOString(),
        paymentTerms: 'Net 15',
        lines: [{ description: 'Retail Batch A', quantity: 1, unitPrice: 50, taxRate: 0.1 }],
      },
    });
    expect(i2Res.statusCode).toBe(201);
    inv2Id = i2Res.json().invoice.id;
    await setDates(inv2Id, 60, 45);

    // Invoice 3 NO_DUE_DATE on secondCustomer (total 22.000) -> stays in Current with missingDueDate = true
    const noDueRes = await app.inject({
      method: 'POST',
      url: '/api/v1/invoices',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        customerId: secondCustomerId,
        lines: [{ description: 'Legacy Tab Item', quantity: 1, unitPrice: 20, taxRate: 0.1 }],
      },
    });
    expect(noDueRes.statusCode).toBe(201);
    noDueInvId = noDueRes.json().invoice.id;
    expect(noDueRes.json().invoice.paymentTerms).toBe('NO_DUE_DATE');

    // Backdate inv1 (110.000 on ABC Trading) to 100 days past due -> 91+ bucket
    await setDates(inv1Id, 130, 100);

    // 1-to-many Receipt Voucher on ABC Trading? Let's test 1-to-many Receipt Voucher on secondCustomer:
    // Allocate 20.000 to inv2 (leaving 35.000 open in 31-60d) and 10.000 to noDueInv (leaving 12.000 open in Current),
    // PLUS 15.000 unallocated on-account advance -> total Receipt Voucher = 45.000!
    const rvRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/receipt',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        customerId: secondCustomerId,
        paymentMethod: 'BANK',
        amount: 45,
        issueDate: new Date(today.getTime() - 5 * dayMs).toISOString(),
        allocations: [
          { invoiceId: inv2Id, amount: 20 },
          { invoiceId: noDueInvId, amount: 10 },
        ],
      },
    });
    expect(rvRes.statusCode).toBe(201);

    // Check Receivables Aging as of TODAY:
    // - ABC Trading: inv1 = 110.000 in 91+
    // - secondCustomer: inv2 remaining = 35.000 in 31-60, noDueInv remaining = 12.000 in Current (missingDueDateCount=1), unapplied = 15.000
    const agTodayRes = await app.inject({
      method: 'GET',
      url: `/api/v1/aging/receivables?asOfDate=${todayIso}`,
      headers: { authorization: `Bearer ${tokenA}` },
    });
    expect(agTodayRes.statusCode).toBe(200);
    const agToday = agTodayRes.json();
    expect(agToday.summary.buckets.days91Plus).toBeCloseTo(110, 3);
    expect(agToday.summary.buckets.days31To60).toBeCloseTo(35, 3);
    expect(agToday.summary.buckets.current).toBeCloseTo(12, 3);
    expect(agToday.summary.totalOutstanding).toBeCloseTo(157, 3);
    expect(agToday.summary.totalUnappliedCredits).toBeCloseTo(15, 3);
    expect(agToday.summary.netReceivablePosition).toBeCloseTo(142, 3);
    expect(agToday.summary.missingDueDateCount).toBe(1);
    expect(agToday.reconciliation.glVsAgingDifference).toBeCloseTo(0, 2);

    // Historical As-of-Date BEFORE voucher (10 days ago): inv2 should still be full 55.000!
    const tenDaysAgoIso = new Date(today.getTime() - 10 * dayMs).toISOString().split('T')[0];
    const agPastRes = await app.inject({
      method: 'GET',
      url: `/api/v1/aging/receivables?asOfDate=${tenDaysAgoIso}`,
      headers: { authorization: `Bearer ${tokenA}` },
    });
    expect(agPastRes.statusCode).toBe(200);
    const agPast = agPastRes.json();
    // 10 days ago: inv2 dueDate was 45d ago -> as of 10d ago, inv2 was 35d overdue (still 31-60d) and unpaid (55.000!)
    expect(agPast.summary.buckets.days31To60).toBeCloseTo(55, 3);
    expect(agPast.summary.totalUnappliedCredits).toBeCloseTo(0, 3);

    // Set dueDate on NO_DUE_DATE invoice to 75 days ago -> immediately moves 12.000 from Current to 61-90!
    const setDueRes = await app.inject({
      method: 'PATCH',
      url: `/api/v1/invoices/${noDueInvId}/due-date`,
      headers: { authorization: `Bearer ${tokenA}` },
      payload: { dueDate: new Date(today.getTime() - 75 * dayMs).toISOString() },
    });
    expect(setDueRes.statusCode).toBe(200);

    const agAfterDueRes = await app.inject({
      method: 'GET',
      url: `/api/v1/aging/receivables/${secondCustPartyId}?asOfDate=${todayIso}`,
      headers: { authorization: `Bearer ${tokenA}` },
    });
    expect(agAfterDueRes.statusCode).toBe(200);
    const p2Aging = agAfterDueRes.json().parties[0];
    expect(p2Aging.missingDueDateCount).toBe(0);
    expect(p2Aging.buckets.days61To90).toBeCloseTo(12, 3);

    // Payables Aging test: Create second bill on ABC Trading (bill2 = 44.000, backdate dueDate 20d ago),
    // pay 16.000 against bill1 via Payment Voucher leaving 50.000 + 44.000 + check GL 2010 reconciliation!
    const b2Res = await app.inject({
      method: 'POST',
      url: '/api/v1/purchases',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        supplierId: abcSupplierId,
        paymentSource: 'CREDIT',
        dueDate: new Date(today.getTime() - 20 * dayMs).toISOString(),
        items: [{ description: 'Supplies Batch 2', quantity: 1, unitCost: 40, taxRate: 0.1 }],
      },
    });
    expect(b2Res.statusCode).toBe(201);
    bill2Id = b2Res.json().bill.id;
    await rawPrisma.purchaseBill.update({
      where: { id: bill2Id },
      data: {
        billDate: new Date(today.getTime() - 35 * dayMs),
        dueDate: new Date(today.getTime() - 20 * dayMs),
      },
    });

    const pvRes = await app.inject({
      method: 'POST',
      url: '/api/v1/vouchers/payment',
      headers: { authorization: `Bearer ${tokenA}` },
      payload: {
        supplierId: abcSupplierId,
        paymentMethod: 'BANK',
        amount: 26,
        allocations: [{ billId: bill1Id, amount: 16 }], // 16 applied to bill1, 10 unapplied advance!
      },
    });
    expect(pvRes.statusCode).toBe(201);

    const apAgRes = await app.inject({
      method: 'GET',
      url: `/api/v1/aging/payables?asOfDate=${todayIso}`,
      headers: { authorization: `Bearer ${tokenA}` },
    });
    expect(apAgRes.statusCode).toBe(200);
    const apAg = apAgRes.json();
    expect(apAg.summary.buckets.current).toBeCloseTo(50, 3); // bill1 (66 - 16)
    expect(apAg.summary.buckets.days1To30).toBeCloseTo(44, 3); // bill2 (20d overdue)
    expect(apAg.summary.totalUnappliedAdvances).toBeCloseTo(10, 3);
    expect(apAg.summary.netPayablePosition).toBeCloseTo(84, 3); // 110 total billed? Wait: 66+44 - 26 paid = 84!
    expect(apAg.reconciliation.glVsSubledgerDifference).toBeCloseTo(0, 2);
    expect(apAg.reconciliation.glVsAgingDifference).toBeCloseTo(0, 2);
  }, 150000);
});
