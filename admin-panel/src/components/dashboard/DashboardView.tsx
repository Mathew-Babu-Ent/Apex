import React from 'react';
import {
  DollarSign,
  Users,
  ShoppingBag,
  TrendingUp,
  ArrowRight,
  AlertCircle,
  Building2,
} from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { MetricCard } from './MetricCard';
import { RevenueChart } from './RevenueChart';
import { PlanDistributionChart } from './PlanDistributionChart';
import { RecentActivitiesList } from './RecentActivitiesList';
import { formatBHD } from '../../utils/formatters';

interface DashboardViewProps {
  onOpenAddTenant?: () => void;
}

export const DashboardView: React.FC<DashboardViewProps> = ({ onOpenAddTenant }) => {
  const { metrics, tenants, invoices, setActiveTab, systemHealth } = useAdmin();

  const overdueInvoices = invoices.filter((i) => i.status === 'OVERDUE');
  const trialTenants = tenants.filter((t) => t.status === 'TRIAL');

  return (
    <div className="space-y-6">
      {/* Clean Slate Connected Banner */}
      {tenants.length === 0 && (
        <div className="bg-gradient-to-r from-indigo-500/15 via-slate-900 to-slate-900 border border-indigo-500/30 rounded-2xl p-6 flex flex-col md:flex-row md:items-center justify-between gap-4">
          <div className="flex items-center space-x-3.5">
            <div className="w-12 h-12 rounded-xl bg-indigo-600/20 border border-indigo-500/40 flex items-center justify-center shrink-0">
              <Building2 className="w-6 h-6 text-indigo-400" />
            </div>
            <div>
              <h4 className="text-base font-bold text-white">Clean Production Slate Connected</h4>
              <p className="text-xs text-slate-300 mt-0.5">
                Backend database is clean. No demo companies exist. You can now onboard real customer organizations.
              </p>
            </div>
          </div>
          {onOpenAddTenant && (
            <button
              onClick={onOpenAddTenant}
              className="px-4 py-2 rounded-xl text-xs font-semibold bg-indigo-600 hover:bg-indigo-500 text-white shadow-md shadow-indigo-600/20 transition-all self-start md:self-auto"
            >
              + Onboard First Customer
            </button>
          )}
        </div>
      )}

      {/* Top Action & Alert Banner */}
      {(overdueInvoices.length > 0 || trialTenants.length > 0) && (
        <div className="bg-gradient-to-r from-amber-500/10 via-indigo-500/10 to-transparent border border-amber-500/30 rounded-2xl p-4 flex flex-col md:flex-row md:items-center justify-between gap-4">
          <div className="flex items-center space-x-3">
            <div className="w-10 h-10 rounded-xl bg-amber-500/20 border border-amber-500/30 flex items-center justify-center shrink-0">
              <AlertCircle className="w-5 h-5 text-amber-400" />
            </div>
            <div>
              <h4 className="text-sm font-bold text-white">Software Owner Attention Required</h4>
              <p className="text-xs text-slate-300 mt-0.5">
                {overdueInvoices.length > 0 && (
                  <span className="text-amber-400 font-semibold mr-3">
                    &bull; {overdueInvoices.length} customer invoice overdue (
                    {formatBHD(overdueInvoices.reduce((s, i) => s + i.totalBHD, 0))})
                  </span>
                )}
                {trialTenants.length > 0 && (
                  <span className="text-sky-400 font-semibold">
                    &bull; {trialTenants.length} customer in 14-day free trial
                  </span>
                )}
              </p>
            </div>
          </div>

          <div className="flex items-center space-x-2 shrink-0">
            {overdueInvoices.length > 0 && (
              <button
                onClick={() => setActiveTab('billing')}
                className="px-3 py-1.5 rounded-lg text-xs font-semibold bg-amber-500/20 text-amber-300 hover:bg-amber-500/30 border border-amber-500/30 transition-all"
              >
                View Invoices
              </button>
            )}
            {trialTenants.length > 0 && (
              <button
                onClick={() => setActiveTab('subscriptions')}
                className="px-3 py-1.5 rounded-lg text-xs font-semibold bg-sky-500/20 text-sky-300 hover:bg-sky-500/30 border border-sky-500/30 transition-all"
              >
                Review Trials
              </button>
            )}
          </div>
        </div>
      )}

      {/* 4 Core SaaS Metric Cards */}
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
        <MetricCard
          title="Monthly Recurring Revenue (MRR)"
          value={formatBHD(metrics.mrrBHD)}
          changePct={metrics.mrrGrowthPct}
          subtext={`ARR Run Rate: ${formatBHD(metrics.arrBHD)}`}
          icon={DollarSign}
          accentColor="indigo"
        />

        <MetricCard
          title="Active Customer Subscriptions"
          value={`${metrics.activeCustomers} Active`}
          subtext={`${metrics.trialCustomers} in Trial &bull; ${metrics.totalCustomers} Total Companies`}
          icon={Users}
          accentColor="emerald"
        />

        <MetricCard
          title="Platform Gross Volume Processed"
          value={formatBHD(metrics.totalPlatformVolumeBHD)}
          subtext={`${metrics.activePosTerminals} Connected POS Terminals`}
          icon={ShoppingBag}
          accentColor="cyan"
        />

        <MetricCard
          title="Average Revenue Per User (ARPU)"
          value={formatBHD(metrics.arpuBHD)}
          subtext={`Customer LTV: ${formatBHD(metrics.ltvBHD)}`}
          icon={TrendingUp}
          accentColor="purple"
        />
      </div>

      {/* Middle Grid: Charts */}
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
        <div className="lg:col-span-2">
          <RevenueChart />
        </div>
        <div>
          <PlanDistributionChart />
        </div>
      </div>

      {/* Bottom Grid: Recent Activity & Infra Health */}
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
        <div className="lg:col-span-2">
          <RecentActivitiesList />
        </div>

        {/* Health Quick Card */}
        <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm flex flex-col justify-between">
          <div>
            <div className="flex items-center justify-between mb-4">
              <h3 className="text-base font-bold text-white tracking-tight">
                Platform Cluster Status
              </h3>
              <span className="text-[10px] font-semibold uppercase px-2 py-0.5 rounded-full bg-emerald-500/10 text-emerald-400 border border-emerald-500/20">
                100% Operational
              </span>
            </div>

            <div className="space-y-3">
              {systemHealth.slice(0, 4).map((h) => (
                <div
                  key={h.serviceName}
                  className="flex items-center justify-between p-2.5 rounded-xl bg-slate-800/40 border border-slate-800 text-xs"
                >
                  <div className="flex items-center space-x-2.5">
                    <span className="w-2 h-2 rounded-full bg-emerald-400" />
                    <span className="font-medium text-slate-200">{h.serviceName.split(' ')[0]}</span>
                  </div>
                  <div className="font-mono text-slate-400 text-[11px]">{h.latencyMs}ms</div>
                </div>
              ))}
            </div>
          </div>

          <button
            onClick={() => setActiveTab('system')}
            className="mt-5 w-full flex items-center justify-center space-x-1.5 py-2.5 rounded-xl text-xs font-semibold bg-slate-800 hover:bg-slate-700/80 text-slate-300 hover:text-white transition-all border border-slate-700/60"
          >
            <span>Inspect System Infrastructure</span>
            <ArrowRight className="w-3.5 h-3.5" />
          </button>
        </div>
      </div>
    </div>
  );
};
