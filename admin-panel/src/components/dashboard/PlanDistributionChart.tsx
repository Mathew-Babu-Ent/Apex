import React from 'react';
import { useAdmin } from '../../context/adminContextShared';
import { formatBHD } from '../../utils/formatters';

export const PlanDistributionChart: React.FC = () => {
  const { tenants, plans } = useAdmin();

  // Compute live breakdown
  const planStats = plans.map((plan) => {
    const matchingTenants = tenants.filter(
      (t) => t.planId === plan.id && (t.status === 'ACTIVE' || t.status === 'PAST_DUE')
    );
    const count = matchingTenants.length;
    let revenueBHD = 0;
    matchingTenants.forEach((t) => {
      revenueBHD += t.billingCycle === 'ANNUAL' ? plan.priceAnnualBHD / 12 : plan.priceMonthlyBHD;
    });

    const color =
      plan.code === 'STARTER'
        ? '#38bdf8'
        : plan.code === 'GROWTH'
        ? '#818cf8'
        : plan.code === 'ENTERPRISE'
        ? '#10b981'
        : '#f59e0b';

    return {
      plan,
      count,
      revenueBHD: Math.round(revenueBHD * 1000) / 1000,
      color,
    };
  });

  const totalRev = planStats.reduce((sum, p) => sum + p.revenueBHD, 0);

  return (
    <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm">
      <div className="flex items-center justify-between mb-4">
        <div>
          <h3 className="text-base font-bold text-white tracking-tight">
            Revenue by Plan Tier
          </h3>
          <p className="text-xs text-slate-400 mt-0.5">
            Active customer distribution & MRR contribution
          </p>
        </div>
        <div className="text-right">
          <div className="text-sm font-bold text-white">{formatBHD(totalRev)}</div>
          <div className="text-[10px] text-slate-400">Total Monthly MRR</div>
        </div>
      </div>

      {/* Stacked Progress Bar */}
      <div className="w-full h-3 rounded-full bg-slate-800 overflow-hidden flex mb-5">
        {planStats.map((item) => {
          const pct = totalRev > 0 ? (item.revenueBHD / totalRev) * 100 : 0;
          if (pct === 0) return null;
          return (
            <div
              key={item.plan.id}
              style={{ width: `${pct}%`, backgroundColor: item.color }}
              className="h-full transition-all"
              title={`${item.plan.name}: ${pct.toFixed(1)}%`}
            />
          );
        })}
      </div>

      {/* Plan Breakdown List */}
      <div className="space-y-3">
        {planStats.map((item) => {
          const share = totalRev > 0 ? ((item.revenueBHD / totalRev) * 100).toFixed(1) : '0';
          return (
            <div
              key={item.plan.id}
              className="flex items-center justify-between p-3 rounded-xl bg-slate-800/40 border border-slate-800 hover:border-slate-700/60 transition-all text-xs"
            >
              <div className="flex items-center space-x-3">
                <span
                  className="w-3 h-3 rounded-md shrink-0"
                  style={{ backgroundColor: item.color }}
                />
                <div>
                  <div className="font-semibold text-white">{item.plan.name}</div>
                  <div className="text-slate-400 text-[11px]">
                    {item.count} active {item.count === 1 ? 'customer' : 'customers'} &bull;{' '}
                    {formatBHD(item.plan.priceMonthlyBHD)}/mo
                  </div>
                </div>
              </div>

              <div className="text-right">
                <div className="font-bold text-slate-200">{formatBHD(item.revenueBHD)}</div>
                <div className="text-slate-400 text-[11px] font-mono">{share}% MRR</div>
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
};
