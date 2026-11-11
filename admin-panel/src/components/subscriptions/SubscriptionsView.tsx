import React, { useState } from 'react';
import {
  Search,
  Filter,
  CreditCard,
  Calendar,
  AlertCircle,
  MoreVertical,
  ArrowUpDown,
  Sparkles,
  Ban,
  CheckCircle2,
  Clock,
  Layers,
} from 'lucide-react';
import { useAdmin } from '../../context/AdminContext';
import { Tenant, SubscriptionStatus } from '../../types/tenant';
import { formatBHD, formatDate, getStatusBadgeClass } from '../../utils/formatters';
import { ChangePlanModal } from './ChangePlanModal';
import { ExtendTrialModal } from './ExtendTrialModal';

export const SubscriptionsView: React.FC = () => {
  const { tenants, plans, suspendTenant, reactivateTenant } = useAdmin();

  const [searchTerm, setSearchTerm] = useState('');
  const [statusFilter, setStatusFilter] = useState<string>('ALL');
  const [planFilter, setPlanFilter] = useState<string>('ALL');

  // Modal states
  const [selectedTenantForPlan, setSelectedTenantForPlan] = useState<Tenant | null>(null);
  const [selectedTenantForTrial, setSelectedTenantForTrial] = useState<Tenant | null>(null);

  // Filter logic
  const filteredTenants = tenants.filter((t) => {
    const matchesSearch =
      t.name.toLowerCase().includes(searchTerm.toLowerCase()) ||
      t.legalName.toLowerCase().includes(searchTerm.toLowerCase()) ||
      t.crNumber.toLowerCase().includes(searchTerm.toLowerCase());

    const matchesStatus = statusFilter === 'ALL' || t.status === statusFilter;
    const matchesPlan = planFilter === 'ALL' || t.planId === planFilter;

    return matchesSearch && matchesStatus && matchesPlan;
  });

  const getMonthlyRevenueForTenant = (t: Tenant) => {
    if (t.status !== 'ACTIVE' && t.status !== 'PAST_DUE') return 0;
    const p = plans.find((plan) => plan.id === t.planId);
    if (!p) return 0;
    return t.billingCycle === 'ANNUAL' ? p.priceAnnualBHD / 12 : p.priceMonthlyBHD;
  };

  return (
    <div className="space-y-6">
      {/* Top Filter Bar */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-4 flex flex-col md:flex-row md:items-center justify-between gap-4">
        {/* Search */}
        <div className="relative flex-1 max-w-md">
          <Search className="w-4 h-4 text-slate-400 absolute left-3.5 top-1/2 -translate-y-1/2" />
          <input
            type="text"
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
            placeholder="Search by customer name, CR #, or company..."
            className="w-full bg-slate-800/80 border border-slate-700/80 rounded-xl pl-9 pr-4 py-2 text-xs text-white placeholder-slate-400 focus:outline-none focus:border-indigo-500"
          />
        </div>

        {/* Status Filter Chips */}
        <div className="flex flex-wrap items-center gap-1.5 text-xs">
          {['ALL', 'ACTIVE', 'TRIAL', 'PAST_DUE', 'SUSPENDED'].map((st) => (
            <button
              key={st}
              onClick={() => setStatusFilter(st)}
              className={`px-3 py-1.5 rounded-lg font-medium transition-all ${
                statusFilter === st
                  ? 'bg-indigo-600 text-white shadow'
                  : 'bg-slate-800/60 text-slate-400 hover:text-slate-200 hover:bg-slate-800'
              }`}
            >
              {st === 'ALL' ? 'All Status' : st.replace('_', ' ')}
            </button>
          ))}
        </div>

        {/* Plan Filter */}
        <div className="shrink-0">
          <select
            value={planFilter}
            onChange={(e) => setPlanFilter(e.target.value)}
            className="bg-slate-800 border border-slate-700 rounded-xl px-3 py-1.5 text-xs text-slate-200 focus:outline-none"
          >
            <option value="ALL">All SaaS Plans</option>
            {plans.map((p) => (
              <option key={p.id} value={p.id}>
                {p.name}
              </option>
            ))}
          </select>
        </div>
      </div>

      {/* Subscriptions Table with Accessible Responsive Markup */}
      <div
        tabIndex={0}
        role="region"
        aria-label="Customer Subscriptions Table"
        className="bg-slate-900 border border-slate-800 rounded-2xl overflow-x-auto shadow-sm"
      >
        <table className="w-full text-left text-xs border-collapse">
          <thead>
            <tr className="border-b border-slate-800 bg-slate-950/60 text-slate-400 font-semibold uppercase tracking-wider text-[11px]">
              <th className="py-3.5 px-4">Customer Business</th>
              <th className="py-3.5 px-4">Subscription Plan</th>
              <th className="py-3.5 px-4">Status</th>
              <th className="py-3.5 px-4">Billing Term</th>
              <th className="py-3.5 px-4">Next Renewal</th>
              <th className="py-3.5 px-4 text-right">Monthly Run Rate</th>
              <th className="py-3.5 px-4 text-right">Actions</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-800/60">
            {filteredTenants.length === 0 ? (
              <tr>
                <td colSpan={7} className="text-center py-16 text-slate-400">
                  <div className="flex flex-col items-center justify-center space-y-2">
                    <div className="font-bold text-slate-300 text-sm">No Active Subscriptions</div>
                    <div className="text-xs text-slate-500 max-w-sm">
                      Demo subscriptions have been purged. Provision a customer business to begin tracking their subscription lifecycle.
                    </div>
                  </div>
                </td>
              </tr>
            ) : (
              filteredTenants.map((t) => {
                const monthlyRev = getMonthlyRevenueForTenant(t);

                return (
                  <tr
                    key={t.id}
                    className="hover:bg-slate-800/40 transition-colors group"
                  >
                    {/* Customer */}
                    <td className="py-3.5 px-4">
                      <div>
                        <div className="font-bold text-white text-sm group-hover:text-indigo-400 transition-colors">
                          {t.name}
                        </div>
                        <div className="text-[11px] text-slate-400 flex items-center space-x-2 mt-0.5">
                          <span>CR: {t.crNumber}</span>
                          <span>&bull;</span>
                          <span>{t.city}, Bahrain</span>
                        </div>
                      </div>
                    </td>

                    {/* Plan */}
                    <td className="py-3.5 px-4">
                      <div className="flex items-center space-x-1.5 font-semibold text-slate-200">
                        <Layers className="w-3.5 h-3.5 text-indigo-400" />
                        <span>{t.planName}</span>
                      </div>
                      <div className="text-[11px] text-slate-400 mt-0.5">
                        {t.usage.currentPosRegisters} POS &bull; {t.usage.currentUsers} Staff
                      </div>
                    </td>

                    {/* Status */}
                    <td className="py-3.5 px-4">
                      <span
                        className={`inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold uppercase tracking-wider ${getStatusBadgeClass(
                          t.status
                        )}`}
                      >
                        {t.status.replace('_', ' ')}
                      </span>
                      {t.trialExpiresAt && t.status === 'TRIAL' && (
                        <div className="text-[10px] text-sky-400 font-medium mt-0.5">
                          Expires: {formatDate(t.trialExpiresAt)}
                        </div>
                      )}
                    </td>

                    {/* Billing Term */}
                    <td className="py-3.5 px-4">
                      <span className="font-semibold text-slate-300">
                        {t.billingCycle === 'ANNUAL' ? 'Annual (Upfront)' : 'Monthly'}
                      </span>
                      <div className="text-[11px] text-slate-400">
                        Auto-Renew: {t.autoRenew ? 'Enabled' : 'Disabled'}
                      </div>
                    </td>

                    {/* Next Renewal */}
                    <td className="py-3.5 px-4">
                      <div className="text-slate-300 font-medium">
                        {formatDate(t.subscriptionRenewsAt)}
                      </div>
                      <div className="text-[10px] text-slate-400">
                        Since {formatDate(t.subscriptionStartedAt)}
                      </div>
                    </td>

                    {/* Monthly Run Rate */}
                    <td className="py-3.5 px-4 text-right">
                      <div className="font-bold text-white font-mono text-sm">
                        {formatBHD(monthlyRev)}
                      </div>
                      <div className="text-[10px] text-slate-400">per month</div>
                    </td>

                    {/* Actions */}
                    <td className="py-3.5 px-4 text-right">
                      <div className="flex items-center justify-end space-x-1.5">
                        <button
                          onClick={() => setSelectedTenantForPlan(t)}
                          className="px-2.5 py-1 rounded-lg text-xs font-semibold bg-indigo-600/20 text-indigo-300 hover:bg-indigo-600/30 border border-indigo-500/30 transition-all"
                        >
                          Change Plan
                        </button>

                        {t.status === 'TRIAL' ? (
                          <button
                            onClick={() => setSelectedTenantForTrial(t)}
                            className="px-2.5 py-1 rounded-lg text-xs font-semibold bg-sky-500/20 text-sky-300 hover:bg-sky-500/30 border border-sky-500/30 transition-all"
                          >
                            +Extend
                          </button>
                        ) : t.status === 'SUSPENDED' ? (
                          <button
                            onClick={() => reactivateTenant(t.id)}
                            className="px-2.5 py-1 rounded-lg text-xs font-semibold bg-emerald-500/20 text-emerald-300 hover:bg-emerald-500/30 border border-emerald-500/30 transition-all"
                          >
                            Reactivate
                          </button>
                        ) : (
                          <button
                            onClick={() =>
                              suspendTenant(
                                t.id,
                                'Manually suspended by software owner from subscriptions table'
                              )
                            }
                            title="Suspend customer access"
                            className="p-1.5 rounded-lg text-slate-400 hover:text-rose-400 hover:bg-rose-500/10 transition-all"
                          >
                            <Ban className="w-3.5 h-3.5" />
                          </button>
                        )}
                      </div>
                    </td>
                  </tr>
                );
              })
            )}
          </tbody>
        </table>
      </div>

      {/* Modals */}
      {selectedTenantForPlan && (
        <ChangePlanModal
          tenant={selectedTenantForPlan}
          onClose={() => setSelectedTenantForPlan(null)}
        />
      )}

      {selectedTenantForTrial && (
        <ExtendTrialModal
          tenant={selectedTenantForTrial}
          onClose={() => setSelectedTenantForTrial(null)}
        />
      )}
    </div>
  );
};
