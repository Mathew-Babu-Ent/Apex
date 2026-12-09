import { DisbursementSource, Prisma } from '@prisma/client';
import { BadRequestError, ForbiddenError } from '../errors/app.error.js';
import { ensureSystemControlAccountInTx } from '../constants/bahrain-accounts.constant.js';

export type FundingSourceInput =
  | 'CASH'
  | 'BANK'
  | 'BANK_TRANSFER'
  | 'PETTY_CASH'
  | 'CREDIT'
  | 'EMPLOYEE_REIMBURSABLE'
  | 'SHAREHOLDER_LOAN'
  | 'OWNER_CAPITAL';

/**
 * Normalizes UI/API payment source strings to Prisma `DisbursementSource`.
 */
export function normalizeDisbursementSource(raw?: string | null): DisbursementSource {
  const up = (raw ?? 'CASH').trim().toUpperCase();
  switch (up) {
    case 'BANK':
    case 'BANK_TRANSFER':
      return DisbursementSource.BANK_TRANSFER;
    case 'CREDIT':
      return DisbursementSource.CREDIT;
    case 'EMPLOYEE_REIMBURSABLE':
      return DisbursementSource.EMPLOYEE_REIMBURSABLE;
    case 'SHAREHOLDER_LOAN':
      return DisbursementSource.SHAREHOLDER_LOAN;
    case 'OWNER_CAPITAL':
      return DisbursementSource.OWNER_CAPITAL;
    case 'CASH':
    case 'PETTY_CASH':
    default:
      return DisbursementSource.CASH;
  }
}

/**
 * Maps a `DisbursementSource` to its GL credit account code.
 * `CREDIT` uses `2010` (Supplier AP) for Purchases/supplier-linked items, or `2020` (Accrued Expenses) for general expenses.
 */
export function resolveCreditAccountForSource(
  source: FundingSourceInput | DisbursementSource,
  opts: { creditAccount?: '1020' | '2010' | '2020' } = {}
): string {
  const up = String(source).toUpperCase();
  if (up === 'CREDIT') return opts.creditAccount ?? '2020';
  if (up === 'EMPLOYEE_REIMBURSABLE') return '2030';
  if (up === 'SHAREHOLDER_LOAN') return '2040';
  if (up === 'OWNER_CAPITAL') return '3010';
  if (up === 'BANK' || up === 'BANK_TRANSFER') return '1020';
  if (up === 'PETTY_CASH') return '1030';
  return '1010';
}

export function isThirdPartyReimbursable(source: FundingSourceInput | DisbursementSource): boolean {
  const up = String(source).toUpperCase();
  return up === 'EMPLOYEE_REIMBURSABLE' || up === 'SHAREHOLDER_LOAN';
}

/**
 * Enforces explicit RBAC permission before posting equity contributions to `3010 Owner's Capital`.
 */
export function assertOwnerCapitalRbac(
  permissions: string[] | undefined,
  source?: string | null
): void {
  if (!source) return;
  if (normalizeDisbursementSource(source) !== DisbursementSource.OWNER_CAPITAL) return;
  const granted = new Set(permissions ?? []);
  if (
    !granted.has('accounting.journal.post') &&
    !granted.has('company.edit') &&
    !granted.has('company.settings')
  ) {
    throw new ForbiddenError(
      "Posting to 3010 Owner's Capital requires 'accounting.journal.post' or 'company.edit' permission."
    );
  }
}

/**
 * Validates `fundedByUserId` (active `CompanyMembership`) or `fundedByPartyId` (tenant `Party`)
 * so 2030/2040/3010 balances never fragment across free-text labels, and ensures required
 * control accounts (`2020`, `2030`, `2040`, `3010`) exist for the tenant.
 */
export async function validateAndEnsureFundingInTx(
  tx: Prisma.TransactionClient,
  companyId: string,
  source: FundingSourceInput | DisbursementSource,
  fundedByUserId?: string | null,
  fundedByLabel?: string | null,
  fundedByPartyId?: string | null
): Promise<{
  creditAccountCode: string;
  isReimbursable: boolean;
  resolvedUserId: string | null;
  resolvedPartyId: string | null;
  resolvedLabel: string | null;
}> {
  const creditAccountCode = resolveCreditAccountForSource(source);
  const reimbursable = isThirdPartyReimbursable(source);
  const requiresIdentity =
    reimbursable || normalizeDisbursementSource(String(source)) === DisbursementSource.OWNER_CAPITAL;

  if (['2020', '2030', '2040', '3010'].includes(creditAccountCode)) {
    await ensureSystemControlAccountInTx(tx, companyId, creditAccountCode);
  }

  let resolvedUserId: string | null = fundedByUserId?.trim() || null;
  let resolvedPartyId: string | null = fundedByPartyId?.trim() || null;
  let resolvedLabel: string | null = fundedByLabel?.trim() || null;

  if (resolvedUserId) {
    const membership = await tx.companyMembership.findFirst({
      where: { companyId, userId: resolvedUserId, status: 'ACTIVE' },
      include: { user: { select: { id: true, fullName: true } } },
    });
    if (!membership) {
      throw new BadRequestError('Selected employee/shareholder does not belong to this company.');
    }
    resolvedLabel = membership.user.fullName;
  }

  if (resolvedPartyId) {
    const party = await tx.party.findFirst({
      where: { id: resolvedPartyId, companyId },
      select: { id: true, name: true },
    });
    if (!party) {
      throw new BadRequestError('Selected shareholder/owner Party does not belong to this company.');
    }
    if (!resolvedLabel) {
      resolvedLabel = party.name;
    }
  }

  if (requiresIdentity && !resolvedUserId && !resolvedPartyId) {
    throw new BadRequestError(
      'Please select a registered User or Party for the funding employee/shareholder (free-text names alone are not allowed).'
    );
  }

  return {
    creditAccountCode,
    isReimbursable: reimbursable,
    resolvedUserId,
    resolvedPartyId,
    resolvedLabel,
  };
}
