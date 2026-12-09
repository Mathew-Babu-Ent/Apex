import Decimal from 'decimal.js';
import { rawPrisma } from '../../core/database/prisma.client.js';
import { BadRequestError, ConflictError, ForbiddenError, NotFoundError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';
import { ensureAccountGroupsAndMapAccountsInTx } from '../../core/constants/bahrain-accounts.constant.js';

export class AccountGroupService {
  /**
   * Returns the hierarchical AccountGroup tree with mapped GL Accounts,
   * subsidiary PartyLedgers, rolled-up group balances (zero double-counting),
   * and live AR/AP Control vs. Subsidiary Ledger reconciliation.
   */
  static async getHierarchyTree(companyId: string) {
    await rawPrisma.$transaction((tx) => ensureAccountGroupsAndMapAccountsInTx(tx, companyId));

    const [groups, accounts, partyLedgers, accountSums, ledgerSums] = await Promise.all([
      rawPrisma.accountGroup.findMany({
        where: { companyId },
        orderBy: [{ sortOrder: 'asc' }, { name: 'asc' }],
      }),
      rawPrisma.account.findMany({
        where: { companyId },
        orderBy: { code: 'asc' },
      }),
      rawPrisma.partyLedger.findMany({
        where: { companyId },
        include: {
          party: {
            select: { id: true, name: true, partyType: true, isActive: true },
          },
          controlAccount: {
            select: { id: true, code: true, name: true },
          },
        },
        orderBy: { code: 'asc' },
      }),
      rawPrisma.journalLine.groupBy({
        by: ['accountId'],
        where: { journalEntry: { companyId, status: { in: ['POSTED', 'REVERSED'] } } },
        _sum: { debit: true, credit: true },
      }),
      rawPrisma.journalLine.groupBy({
        by: ['partyLedgerId'],
        where: {
          partyLedgerId: { not: null },
          journalEntry: { companyId, status: { in: ['POSTED', 'REVERSED'] } },
        },
        _sum: { debit: true, credit: true },
      }),
    ]);

    const accSumMap = new Map<string, { debit: Decimal; credit: Decimal }>();
    for (const row of accountSums) {
      accSumMap.set(row.accountId, {
        debit: new Decimal((row._sum.debit ?? 0).toString()),
        credit: new Decimal((row._sum.credit ?? 0).toString()),
      });
    }

    const ledgerSumMap = new Map<string, { debit: Decimal; credit: Decimal }>();
    for (const row of ledgerSums) {
      if (!row.partyLedgerId) continue;
      ledgerSumMap.set(row.partyLedgerId, {
        debit: new Decimal((row._sum.debit ?? 0).toString()),
        credit: new Decimal((row._sum.credit ?? 0).toString()),
      });
    }

    const enrichedAccounts = accounts.map((acc) => {
      const s = accSumMap.get(acc.id) ?? { debit: new Decimal(0), credit: new Decimal(0) };
      const net = acc.normalBalance === 'DEBIT' ? s.debit.sub(s.credit) : s.credit.sub(s.debit);
      return {
        ...acc,
        debitTotal: BHDDecimal.roundBHD(s.debit).toNumber(),
        creditTotal: BHDDecimal.roundBHD(s.credit).toNumber(),
        balance: BHDDecimal.roundBHD(net).toNumber(),
      };
    });

    const enrichedLedgers = partyLedgers.map((pl) => {
      const s = ledgerSumMap.get(pl.id) ?? { debit: new Decimal(0), credit: new Decimal(0) };
      const net = pl.ledgerType === 'CUSTOMER' ? s.debit.sub(s.credit) : s.credit.sub(s.debit);
      return {
        id: pl.id,
        partyId: pl.partyId,
        partyName: pl.party.name,
        partyType: pl.party.partyType,
        partyIsActive: pl.party.isActive,
        ledgerType: pl.ledgerType,
        controlAccountId: pl.controlAccountId,
        controlAccountCode: pl.controlAccount.code,
        controlAccountName: pl.controlAccount.name,
        groupId: pl.groupId,
        code: pl.code,
        name: pl.name,
        isActive: pl.isActive,
        debitTotal: BHDDecimal.roundBHD(s.debit).toNumber(),
        creditTotal: BHDDecimal.roundBHD(s.credit).toNumber(),
        balance: BHDDecimal.roundBHD(net).toNumber(),
      };
    });

    // Roll up GL account balances recursively by group (subsidiary ledgers excluded to avoid double counting)
    const directBalanceByGroup = new Map<string, Decimal>();
    for (const acc of enrichedAccounts) {
      if (!acc.groupId) continue;
      const cur = directBalanceByGroup.get(acc.groupId) ?? new Decimal(0);
      directBalanceByGroup.set(acc.groupId, cur.add(acc.balance));
    }

    const childrenByParent = new Map<string, string[]>();
    for (const g of groups) {
      if (!g.parentGroupId) continue;
      const arr = childrenByParent.get(g.parentGroupId) ?? [];
      arr.push(g.id);
      childrenByParent.set(g.parentGroupId, arr);
    }

    const rolledUpCache = new Map<string, Decimal>();
    const computeGroupTotal = (groupId: string, visited = new Set<string>()): Decimal => {
      if (rolledUpCache.has(groupId)) return rolledUpCache.get(groupId)!;
      if (visited.has(groupId)) return new Decimal(0);
      visited.add(groupId);
      let total = directBalanceByGroup.get(groupId) ?? new Decimal(0);
      for (const childId of childrenByParent.get(groupId) ?? []) {
        total = total.add(computeGroupTotal(childId, visited));
      }
      rolledUpCache.set(groupId, total);
      return total;
    };

    const enrichedGroups = groups.map((g) => ({
      ...g,
      balance: BHDDecimal.roundBHD(computeGroupTotal(g.id)).toNumber(),
      totalBalance: BHDDecimal.roundBHD(computeGroupTotal(g.id)).toNumber(),
    }));

    const accountsByGroupId = new Map<string, typeof enrichedAccounts>();
    for (const acc of enrichedAccounts) {
      if (!acc.groupId) continue;
      const arr = accountsByGroupId.get(acc.groupId) ?? [];
      arr.push(acc);
      accountsByGroupId.set(acc.groupId, arr);
    }

    const ledgersByGroupId = new Map<string, typeof enrichedLedgers>();
    for (const pl of enrichedLedgers) {
      if (!pl.groupId) continue;
      const arr = ledgersByGroupId.get(pl.groupId) ?? [];
      arr.push(pl);
      ledgersByGroupId.set(pl.groupId, arr);
    }

    const groupById = new Map(enrichedGroups.map((g) => [g.id, g]));
    const buildNode = (groupId: string): any => {
      const g = groupById.get(groupId)!;
      const childIds = childrenByParent.get(groupId) ?? [];
      return {
        ...g,
        accounts: accountsByGroupId.get(groupId) ?? [],
        partyLedgers: ledgersByGroupId.get(groupId) ?? [],
        children: childIds.map(buildNode),
      };
    };
    const rootNodes = enrichedGroups.filter((g) => !g.parentGroupId).map((r) => buildNode(r.id));

    const arControl = enrichedAccounts.find((a) => a.code === '1200');
    const apControl = enrichedAccounts.find((a) => a.code === '2010');
    const customerLedgers = enrichedLedgers.filter((l) => l.ledgerType === 'CUSTOMER');
    const supplierLedgers = enrichedLedgers.filter((l) => l.ledgerType === 'SUPPLIER');

    const sumCustomerLedgers = BHDDecimal.roundBHD(
      customerLedgers.reduce((s, l) => s.add(l.balance), new Decimal(0))
    ).toNumber();
    const sumSupplierLedgers = BHDDecimal.roundBHD(
      supplierLedgers.reduce((s, l) => s.add(l.balance), new Decimal(0))
    ).toNumber();

    return {
      groups: rootNodes,
      flatGroups: enrichedGroups,
      accounts: enrichedAccounts,
      partyLedgers: enrichedLedgers,
      reconciliation: {
        arControlBalance: arControl?.balance ?? 0,
        sumCustomerLedgers,
        arDifference: BHDDecimal.roundBHD(
          new Decimal(arControl?.balance ?? 0).sub(sumCustomerLedgers)
        ).toNumber(),
        apControlBalance: apControl?.balance ?? 0,
        sumSupplierLedgers,
        apDifference: BHDDecimal.roundBHD(
          new Decimal(apControl?.balance ?? 0).sub(sumSupplierLedgers)
        ).toNumber(),
      },
    };
  }

  /**
   * Creates a subgroup under an existing parent group, inheriting rootType, normalBalance, and reportType.
   */
  static async createGroup(
    companyId: string,
    input: { name: string; code?: string | null; parentGroupId: string; sortOrder?: number }
  ) {
    const parent = await rawPrisma.accountGroup.findFirst({
      where: { id: input.parentGroupId, companyId },
    });
    if (!parent) {
      throw new NotFoundError('Parent AccountGroup', input.parentGroupId);
    }

    const existing = await rawPrisma.accountGroup.findFirst({
      where: { companyId, name: input.name.trim(), parentGroupId: parent.id },
    });
    if (existing) {
      throw new ConflictError(`Group '${input.name.trim()}' already exists under '${parent.name}'.`);
    }

    return rawPrisma.accountGroup.create({
      data: {
        companyId,
        name: input.name.trim(),
        code: input.code?.trim() || null,
        parentGroupId: parent.id,
        rootType: parent.rootType,
        normalBalance: parent.normalBalance,
        reportType: parent.reportType,
        sortOrder: input.sortOrder ?? 100,
        isSystem: false,
        isActive: true,
      },
    });
  }

  /**
   * Updates an AccountGroup while guarding against cross-root reparenting and parent-child cycles.
   */
  static async updateGroup(
    companyId: string,
    groupId: string,
    input: {
      name?: string;
      code?: string | null;
      parentGroupId?: string;
      sortOrder?: number;
      isActive?: boolean;
    }
  ) {
    const group = await rawPrisma.accountGroup.findFirst({
      where: { id: groupId, companyId },
    });
    if (!group) {
      throw new NotFoundError('AccountGroup', groupId);
    }

    if (group.isSystem && input.isActive === false) {
      throw new ForbiddenError(`System account group '${group.name}' cannot be deactivated.`);
    }

    let nextParentId = group.parentGroupId;
    if (input.parentGroupId !== undefined && input.parentGroupId !== group.parentGroupId) {
      if (!group.parentGroupId) {
        throw new ForbiddenError('Root accounting classification groups cannot be moved.');
      }
      if (input.parentGroupId === group.id) {
        throw new BadRequestError('An AccountGroup cannot be its own parent.');
      }

      const targetParent = await rawPrisma.accountGroup.findFirst({
        where: { id: input.parentGroupId, companyId },
      });
      if (!targetParent) {
        throw new NotFoundError('Target Parent AccountGroup', input.parentGroupId);
      }
      if (targetParent.rootType !== group.rootType) {
        throw new BadRequestError(
          `Cannot move ${group.rootType} group '${group.name}' under ${targetParent.rootType} group '${targetParent.name}'.`
        );
      }

      // Cycle detection: walk ancestors of targetParent up to root
      const allGroups = await rawPrisma.accountGroup.findMany({
        where: { companyId },
        select: { id: true, parentGroupId: true },
      });
      const parentById = new Map(allGroups.map((g) => [g.id, g.parentGroupId]));
      let cursor: string | null | undefined = targetParent.id;
      const seen = new Set<string>();
      while (cursor) {
        if (cursor === group.id) {
          throw new BadRequestError('Circular parent-child group hierarchy is not permitted.');
        }
        if (seen.has(cursor)) break;
        seen.add(cursor);
        cursor = parentById.get(cursor);
      }
      nextParentId = targetParent.id;
    }

    return rawPrisma.accountGroup.update({
      where: { id: group.id },
      data: {
        ...(input.name !== undefined ? { name: input.name.trim() } : {}),
        ...(input.code !== undefined ? { code: input.code?.trim() || null } : {}),
        ...(input.parentGroupId !== undefined ? { parentGroupId: nextParentId } : {}),
        ...(input.sortOrder !== undefined ? { sortOrder: input.sortOrder } : {}),
        ...(input.isActive !== undefined ? { isActive: input.isActive } : {}),
      },
    });
  }

  /**
   * Deletes an empty custom AccountGroup. System groups and non-empty groups are protected.
   */
  static async deleteGroup(companyId: string, groupId: string) {
    const group = await rawPrisma.accountGroup.findFirst({
      where: { id: groupId, companyId },
      include: {
        _count: {
          select: { subgroups: true, accounts: true, partyLedgers: true },
        },
      },
    });
    if (!group) {
      throw new NotFoundError('AccountGroup', groupId);
    }
    if (group.isSystem) {
      throw new ForbiddenError(`System group '${group.name}' cannot be deleted.`);
    }
    if (group._count.subgroups > 0 || group._count.accounts > 0 || group._count.partyLedgers > 0) {
      throw new BadRequestError(
        `Cannot delete '${group.name}' because it contains subgroups, accounts, or party ledgers. Move or deactivate them first.`
      );
    }

    await rawPrisma.accountGroup.delete({ where: { id: group.id } });
    return { success: true, message: `Group '${group.name}' deleted.` };
  }
}
