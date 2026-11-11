/**
 * Format amounts in Bahraini Dinar (BHD) with strict 3-decimal precision
 * Example: formatBHD(45.5) => "BHD 45.500"
 */
export function formatBHD(amount: number | null | undefined): string {
  if (amount === null || amount === undefined || isNaN(amount)) {
    return 'BHD 0.000';
  }
  return `BHD ${amount.toLocaleString('en-US', {
    minimumFractionDigits: 3,
    maximumFractionDigits: 3,
  })}`;
}

export function formatDate(dateString: string | null | undefined): string {
  if (!dateString) return '-';
  try {
    const d = new Date(dateString);
    return d.toLocaleDateString('en-GB', {
      day: '2-digit',
      month: 'short',
      year: 'numeric',
    });
  } catch {
    return dateString;
  }
}

export function formatDateTime(dateString: string | null | undefined): string {
  if (!dateString) return '-';
  try {
    const d = new Date(dateString);
    return d.toLocaleDateString('en-GB', {
      day: '2-digit',
      month: 'short',
      year: 'numeric',
      hour: '2-digit',
      minute: '2-digit',
    });
  } catch {
    return dateString;
  }
}

export function getStatusBadgeClass(status: string): string {
  switch (status.toUpperCase()) {
    case 'ACTIVE':
    case 'PAID':
    case 'HEALTHY':
      return 'bg-emerald-500/15 text-emerald-400 border border-emerald-500/30';
    case 'TRIAL':
    case 'PENDING':
    case 'INFO':
      return 'bg-sky-500/15 text-sky-400 border border-sky-500/30';
    case 'PAST_DUE':
    case 'OVERDUE':
    case 'DEGRADED':
    case 'WARNING':
      return 'bg-amber-500/15 text-amber-400 border border-amber-500/30';
    case 'SUSPENDED':
    case 'CANCELLED':
    case 'DOWN':
    case 'CRITICAL':
    case 'VOID':
      return 'bg-rose-500/15 text-rose-400 border border-rose-500/30';
    default:
      return 'bg-slate-700/50 text-slate-300 border border-slate-600/50';
  }
}
