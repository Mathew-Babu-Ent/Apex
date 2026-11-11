import React, { useState } from 'react';
import { Check, Edit, Users, Sparkles, Layers, DollarSign } from 'lucide-react';
import { useAdmin } from '../../context/AdminContext';
import { SubscriptionPlan } from '../../types/subscription';
import { formatBHD } from '../../utils/formatters';
import { EditPlanModal } from './EditPlanModal';

export const PlansView: React.FC = () => {
  const { plans, tenants } = useAdmin();
  const [selectedPlanForEdit, setSelectedPlanForEdit] = useState<SubscriptionPlan | null>(null);
  const [annualBilling, setAnnualBilling] = useState(false);

  return (
    <div className="space-y-6">
      {/* Top Controls & Billing Cycle Selector */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 flex flex-col md:flex-row md:items-center justify-between gap-4">
        <div>
          <h2 className="text-base font-bold text-white tracking-tight">
            SaaS Subscription Tiers & Feature Matrix
          </h2>
          <p className="text-xs text-slate-400 mt-0.5">
            Configure subscription packages, Bahraini Dinar pricing, quotas, and feature flags
          </p>
        </div>

        {/* Annual / Monthly Toggle */}
        <div className="flex items-center space-x-2 bg-slate-800/80 p-1 rounded-xl border border-slate-700 text-xs">
          <button
            onClick={() => setAnnualBilling(false)}
            className={`px-3 py-1.5 rounded-lg font-semibold transition-all ${
              !annualBilling
                ? 'bg-indigo-600 text-white shadow'
                : 'text-slate-400 hover:text-slate-200'
            }`}
          >
            Monthly Pricing
          </button>
          <button
            onClick={() => setAnnualBilling(true)}
            className={`px-3 py-1.5 rounded-lg font-semibold transition-all flex items-center space-x-1.5 ${
              annualBilling
                ? 'bg-indigo-600 text-white shadow'
                : 'text-slate-400 hover:text-slate-200'
            }`}
          >
            <span>Annual Upfront</span>
            <span className="text-[10px] px-1.5 py-0.2 rounded bg-emerald-500/20 text-emerald-400 font-bold border border-emerald-500/30">
              17% OFF
            </span>
          </button>
        </div>
      </div>

      {/* Plans Pricing Grid */}
      <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-6">
        {plans.map((p) => {
          const matchingTenants = tenants.filter(
            (t) => t.planId === p.id && (t.status === 'ACTIVE' || t.status === 'PAST_DUE')
          );
          const price = annualBilling ? p.priceAnnualBHD : p.priceMonthlyBHD;

          return (
            <div
              key={p.id}
              className={`bg-slate-900 border rounded-2xl p-6 flex flex-col justify-between transition-all relative ${
                p.isPopular
                  ? 'border-indigo-500/80 shadow-lg shadow-indigo-500/10 ring-1 ring-indigo-500/30'
                  : 'border-slate-800 hover:border-slate-700'
              }`}
            >
              {p.isPopular && (
                <div className="absolute -top-3 left-1/2 -translate-x-1/2 bg-gradient-to-r from-indigo-500 to-cyan-500 text-white text-[10px] font-extrabold uppercase tracking-wider px-3 py-0.5 rounded-full shadow-sm">
                  Most Popular
                </div>
              )}

              <div>
                <div className="flex items-center justify-between mb-2">
                  <h3 className="font-bold text-white text-base">{p.name}</h3>
                  <button
                    onClick={() => setSelectedPlanForEdit(p)}
                    className="p-1 rounded-lg text-slate-400 hover:text-indigo-400 hover:bg-slate-800 transition-colors"
                    title="Edit Plan Configuration"
                  >
                    <Edit className="w-4 h-4" />
                  </button>
                </div>

                <p className="text-xs text-slate-400 min-h-[36px] line-clamp-2 mb-4">
                  {p.description}
                </p>

                {/* Price */}
                <div className="pb-4 mb-4 border-b border-slate-800">
                  <div className="flex items-baseline space-x-1">
                    <span className="text-2xl font-black text-white font-mono">
                      {formatBHD(price)}
                    </span>
                    <span className="text-xs text-slate-400">
                      /{annualBilling ? 'year' : 'month'}
                    </span>
                  </div>
                  {annualBilling && (
                    <div className="text-[11px] text-emerald-400 font-semibold mt-1">
                      Includes 2 months free discount
                    </div>
                  )}
                </div>

                {/* Quotas */}
                <div className="space-y-2 mb-5 text-xs text-slate-300">
                  <div className="flex items-center justify-between py-1 border-b border-slate-800/60">
                    <span className="text-slate-400">POS Terminals</span>
                    <span className="font-bold">{p.limits.maxPosRegisters} Registers</span>
                  </div>
                  <div className="flex items-center justify-between py-1 border-b border-slate-800/60">
                    <span className="text-slate-400">Staff Members</span>
                    <span className="font-bold">{p.limits.maxUsers} Users</span>
                  </div>
                  <div className="flex items-center justify-between py-1 border-b border-slate-800/60">
                    <span className="text-slate-400">Outlets & Branches</span>
                    <span className="font-bold">{p.limits.maxBranches} Branches</span>
                  </div>
                  <div className="flex items-center justify-between py-1">
                    <span className="text-slate-400">Cloud Storage</span>
                    <span className="font-bold">{(p.limits.storageMb / 1024).toFixed(0)} GB</span>
                  </div>
                </div>

                {/* Highlights */}
                <div className="space-y-2">
                  <span className="text-[11px] font-semibold uppercase tracking-wider text-slate-400 block mb-1">
                    Included Features
                  </span>
                  {p.highlightFeatures.map((feat, idx) => (
                    <div key={idx} className="flex items-start space-x-2 text-xs text-slate-300">
                      <Check className="w-3.5 h-3.5 text-indigo-400 mt-0.5 shrink-0" />
                      <span>{feat}</span>
                    </div>
                  ))}
                </div>
              </div>

              {/* Card Footer: Active Customers on this plan */}
              <div className="mt-6 pt-4 border-t border-slate-800 flex items-center justify-between">
                <div className="flex items-center space-x-1.5 text-xs text-slate-400">
                  <Users className="w-3.5 h-3.5 text-slate-400" />
                  <span>
                    <strong className="text-white font-semibold">{matchingTenants.length}</strong>{' '}
                    active {matchingTenants.length === 1 ? 'customer' : 'customers'}
                  </span>
                </div>

                <button
                  onClick={() => setSelectedPlanForEdit(p)}
                  className="px-3 py-1 rounded-lg text-xs font-semibold bg-slate-800 hover:bg-slate-700 text-slate-200 transition-all border border-slate-700/60"
                >
                  Configure
                </button>
              </div>
            </div>
          );
        })}
      </div>

      {/* Edit Plan Modal */}
      {selectedPlanForEdit && (
        <EditPlanModal
          plan={selectedPlanForEdit}
          onClose={() => setSelectedPlanForEdit(null)}
        />
      )}
    </div>
  );
};
