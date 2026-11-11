import React, { useState } from 'react';
import { X, Check, ArrowRight, ShieldCheck, Zap } from 'lucide-react';
import { useAdmin } from '../../context/AdminContext';
import { Tenant, BillingCycle } from '../../types/tenant';
import { formatBHD } from '../../utils/formatters';

interface ChangePlanModalProps {
  tenant: Tenant;
  onClose: () => void;
}

export const ChangePlanModal: React.FC<ChangePlanModalProps> = ({ tenant, onClose }) => {
  const { plans, changeTenantPlan } = useAdmin();
  const [selectedPlanId, setSelectedPlanId] = useState<string>(tenant.planId);
  const [billingCycle, setBillingCycle] = useState<BillingCycle>(tenant.billingCycle);

  const selectedPlan = plans.find((p) => p.id === selectedPlanId);

  const handleSave = () => {
    changeTenantPlan(tenant.id, selectedPlanId, billingCycle);
    onClose();
  };

  return (
    <div className="fixed inset-0 z-50 bg-black/70 backdrop-blur-sm flex items-center justify-center p-4">
      <div className="bg-slate-900 border border-slate-800 rounded-2xl max-w-2xl w-full p-6 shadow-2xl animate-in fade-in zoom-in-95">
        {/* Header */}
        <div className="flex items-center justify-between pb-4 border-b border-slate-800">
          <div>
            <h3 className="text-base font-bold text-white">
              Modify Subscription Plan
            </h3>
            <p className="text-xs text-slate-400 mt-0.5">
              Customer: <span className="text-slate-200 font-semibold">{tenant.name}</span> &bull; CR{' '}
              {tenant.crNumber}
            </p>
          </div>
          <button
            onClick={onClose}
            className="p-1 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        {/* Billing Cycle Toggle */}
        <div className="my-5 flex items-center justify-between p-3 rounded-xl bg-slate-800/50 border border-slate-700/60">
          <span className="text-xs text-slate-300 font-medium">Billing Term</span>
          <div className="flex items-center space-x-1 bg-slate-900 p-1 rounded-lg border border-slate-700 text-xs">
            <button
              type="button"
              onClick={() => setBillingCycle('MONTHLY')}
              className={`px-3 py-1 rounded-md font-semibold transition-all ${
                billingCycle === 'MONTHLY'
                  ? 'bg-indigo-600 text-white shadow'
                  : 'text-slate-400 hover:text-slate-200'
              }`}
            >
              Monthly Billing
            </button>
            <button
              type="button"
              onClick={() => setBillingCycle('ANNUAL')}
              className={`px-3 py-1 rounded-md font-semibold transition-all flex items-center space-x-1 ${
                billingCycle === 'ANNUAL'
                  ? 'bg-indigo-600 text-white shadow'
                  : 'text-slate-400 hover:text-slate-200'
              }`}
            >
              <span>Annual (Save ~17%)</span>
            </button>
          </div>
        </div>

        {/* Plan Selection Cards */}
        <div className="grid grid-cols-1 md:grid-cols-3 gap-3 my-4">
          {plans.map((p) => {
            const isSelected = selectedPlanId === p.id;
            const price = billingCycle === 'ANNUAL' ? p.priceAnnualBHD : p.priceMonthlyBHD;

            return (
              <div
                key={p.id}
                onClick={() => setSelectedPlanId(p.id)}
                className={`p-4 rounded-xl border cursor-pointer transition-all flex flex-col justify-between ${
                  isSelected
                    ? 'bg-indigo-600/15 border-indigo-500 shadow-md ring-1 ring-indigo-500/50'
                    : 'bg-slate-800/40 border-slate-700/60 hover:border-slate-600'
                }`}
              >
                <div>
                  <div className="flex items-center justify-between mb-1">
                    <span className="font-bold text-white text-sm">{p.name}</span>
                    {isSelected && (
                      <span className="w-5 h-5 rounded-full bg-indigo-600 flex items-center justify-center text-white">
                        <Check className="w-3 h-3 stroke-[3]" />
                      </span>
                    )}
                  </div>
                  <div className="text-xs text-slate-400 line-clamp-2 mb-3">
                    {p.description}
                  </div>
                </div>

                <div className="pt-2 border-t border-slate-700/50">
                  <div className="text-lg font-extrabold text-white">
                    {formatBHD(price)}
                    <span className="text-[10px] text-slate-400 font-normal">
                      /{billingCycle === 'ANNUAL' ? 'yr' : 'mo'}
                    </span>
                  </div>
                  <div className="text-[11px] text-slate-400 mt-1">
                    Up to {p.limits.maxPosRegisters} POS &bull; {p.limits.maxUsers} Users
                  </div>
                </div>
              </div>
            );
          })}
        </div>

        {/* Selected Plan Details & Summary */}
        {selectedPlan && (
          <div className="p-3.5 rounded-xl bg-slate-950/60 border border-slate-800 text-xs">
            <div className="font-semibold text-slate-300 mb-2 flex items-center space-x-1.5">
              <Zap className="w-3.5 h-3.5 text-amber-400" />
              <span>Features Unlocked for Tenant:</span>
            </div>
            <div className="grid grid-cols-2 gap-2 text-slate-400">
              <div className="flex items-center space-x-1.5">
                <Check className="w-3.5 h-3.5 text-emerald-400 shrink-0" />
                <span>NBR Tax Invoicing ({selectedPlan.features.nbrTaxInvoicing ? 'Yes' : 'No'})</span>
              </div>
              <div className="flex items-center space-x-1.5">
                <Check className="w-3.5 h-3.5 text-emerald-400 shrink-0" />
                <span>AVCO Moving Inventory ({selectedPlan.features.inventoryAvco ? 'Yes' : 'No'})</span>
              </div>
              <div className="flex items-center space-x-1.5">
                <Check className="w-3.5 h-3.5 text-emerald-400 shrink-0" />
                <span>Multi-Branch POS ({selectedPlan.features.multiBranch ? 'Yes' : 'No'})</span>
              </div>
              <div className="flex items-center space-x-1.5">
                <Check className="w-3.5 h-3.5 text-emerald-400 shrink-0" />
                <span>WhatsApp Receipts Outbox ({selectedPlan.features.whatsappOutbox ? 'Yes' : 'No'})</span>
              </div>
            </div>
          </div>
        )}

        {/* Footer Actions */}
        <div className="mt-6 pt-4 border-t border-slate-800 flex items-center justify-end space-x-3">
          <button
            type="button"
            onClick={onClose}
            className="px-4 py-2 rounded-xl text-xs font-semibold text-slate-400 hover:text-white hover:bg-slate-800 transition-all"
          >
            Cancel
          </button>
          <button
            type="button"
            onClick={handleSave}
            className="px-5 py-2 rounded-xl text-xs font-semibold bg-indigo-600 hover:bg-indigo-500 text-white shadow-lg shadow-indigo-600/20 transition-all flex items-center space-x-1.5"
          >
            <span>Apply Plan Modification</span>
            <ArrowRight className="w-3.5 h-3.5" />
          </button>
        </div>
      </div>
    </div>
  );
};
