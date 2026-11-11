import React, { useState } from 'react';
import { X, ArrowRight } from 'lucide-react';
import { useAdmin } from '../../context/AdminContext';
import { SubscriptionPlan } from '../../types/subscription';
import { formatBHD } from '../../utils/formatters';

interface EditPlanModalProps {
  plan: SubscriptionPlan;
  onClose: () => void;
}

export const EditPlanModal: React.FC<EditPlanModalProps> = ({ plan, onClose }) => {
  const { updatePlan } = useAdmin();

  const [name, setName] = useState(plan.name);
  const [description, setDescription] = useState(plan.description);
  const [priceMonthlyBHD, setPriceMonthlyBHD] = useState(plan.priceMonthlyBHD);
  const [priceAnnualBHD, setPriceAnnualBHD] = useState(plan.priceAnnualBHD);

  // Limits
  const [maxUsers, setMaxUsers] = useState(plan.limits.maxUsers);
  const [maxBranches, setMaxBranches] = useState(plan.limits.maxBranches);
  const [maxPosRegisters, setMaxPosRegisters] = useState(plan.limits.maxPosRegisters);

  // Feature Toggles
  const [features, setFeatures] = useState({ ...plan.features });

  const handleToggle = (key: keyof typeof features) => {
    setFeatures((prev) => ({ ...prev, [key]: !prev[key] }));
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    updatePlan(plan.id, {
      name,
      description,
      priceMonthlyBHD: Number(priceMonthlyBHD),
      priceAnnualBHD: Number(priceAnnualBHD),
      limits: {
        ...plan.limits,
        maxUsers: Number(maxUsers),
        maxBranches: Number(maxBranches),
        maxPosRegisters: Number(maxPosRegisters),
      },
      features,
    });
    onClose();
  };

  return (
    <div className="fixed inset-0 z-50 bg-black/70 backdrop-blur-sm flex items-center justify-center p-4">
      <div className="bg-slate-900 border border-slate-800 rounded-2xl max-w-xl w-full p-6 shadow-2xl animate-in fade-in zoom-in-95 max-h-[90vh] overflow-y-auto">
        <div className="flex items-center justify-between pb-3 border-b border-slate-800">
          <div>
            <h3 className="text-base font-bold text-white">Edit Plan Configuration</h3>
            <p className="text-xs text-slate-400 mt-0.5">{plan.name}</p>
          </div>
          <button
            onClick={onClose}
            className="p-1 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="mt-4 space-y-4 text-xs">
          {/* Plan Name & Desc */}
          <div>
            <label className="block font-semibold text-slate-300 mb-1">Plan Title</label>
            <input
              type="text"
              required
              value={name}
              onChange={(e) => setName(e.target.value)}
              className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none focus:border-indigo-500"
            />
          </div>

          <div>
            <label className="block font-semibold text-slate-300 mb-1">Marketing Description</label>
            <textarea
              rows={2}
              value={description}
              onChange={(e) => setDescription(e.target.value)}
              className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none focus:border-indigo-500"
            />
          </div>

          {/* Pricing BHD */}
          <div className="grid grid-cols-2 gap-3 p-3.5 rounded-xl bg-slate-800/40 border border-slate-700/60">
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Monthly Price (BHD)
              </label>
              <input
                type="number"
                step="0.5"
                min="0"
                required
                value={priceMonthlyBHD}
                onChange={(e) => setPriceMonthlyBHD(parseFloat(e.target.value) || 0)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono font-bold focus:outline-none focus:border-indigo-500"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Annual Price (BHD)
              </label>
              <input
                type="number"
                step="1"
                min="0"
                required
                value={priceAnnualBHD}
                onChange={(e) => setPriceAnnualBHD(parseFloat(e.target.value) || 0)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono font-bold focus:outline-none focus:border-indigo-500"
              />
            </div>
          </div>

          {/* Quotas */}
          <div className="grid grid-cols-3 gap-3">
            <div>
              <label className="block font-semibold text-slate-300 mb-1">Max Users</label>
              <input
                type="number"
                min="1"
                value={maxUsers}
                onChange={(e) => setMaxUsers(parseInt(e.target.value) || 1)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">Max Branches</label>
              <input
                type="number"
                min="1"
                value={maxBranches}
                onChange={(e) => setMaxBranches(parseInt(e.target.value) || 1)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">Max POS Registers</label>
              <input
                type="number"
                min="1"
                value={maxPosRegisters}
                onChange={(e) => setMaxPosRegisters(parseInt(e.target.value) || 1)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none"
              />
            </div>
          </div>

          {/* Features Checkboxes */}
          <div>
            <label className="block font-semibold text-slate-300 mb-2">
              Default Included Entitlements
            </label>
            <div className="space-y-1.5">
              {[
                { k: 'posEngine', l: 'POS Engine & Cashier Shifts' },
                { k: 'inventoryAvco', l: 'Moving AVCO Cost Valuation' },
                { k: 'nbrTaxInvoicing', l: 'NBR Compliant Tax Invoices' },
                { k: 'whatsappOutbox', l: 'WhatsApp Receipts Outbox' },
                { k: 'financialReports', l: 'Full Accounting General Ledger' },
                { k: 'multiBranch', l: 'Multi-Branch Consolidation' },
                { k: 'apiAccess', l: 'External REST API & Webhooks' },
                { k: 'aiFinancialInsights', l: 'AI Financial Forecasting' },
              ].map(({ k, l }) => {
                const active = !!features[k as keyof typeof features];
                return (
                  <label
                    key={k}
                    className="flex items-center space-x-2 p-2 rounded-lg bg-slate-800/40 border border-slate-800 cursor-pointer hover:bg-slate-800/70"
                  >
                    <input
                      type="checkbox"
                      checked={active}
                      onChange={() => handleToggle(k as keyof typeof features)}
                      className="rounded bg-slate-900 border-slate-700 text-indigo-600 focus:ring-0"
                    />
                    <span className="text-slate-300">{l}</span>
                  </label>
                );
              })}
            </div>
          </div>

          <div className="pt-3 border-t border-slate-800 flex justify-end space-x-2">
            <button
              type="button"
              onClick={onClose}
              className="px-4 py-2 rounded-xl text-xs font-semibold text-slate-400 hover:text-white hover:bg-slate-800"
            >
              Cancel
            </button>
            <button
              type="submit"
              className="px-5 py-2 rounded-xl text-xs font-semibold bg-indigo-600 hover:bg-indigo-500 text-white shadow-lg shadow-indigo-600/20 flex items-center space-x-1.5"
            >
              <span>Save Plan Changes</span>
              <ArrowRight className="w-3.5 h-3.5" />
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};
