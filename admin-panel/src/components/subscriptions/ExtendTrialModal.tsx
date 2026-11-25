import React, { useState } from 'react';
import { X, ArrowRight } from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { Tenant } from '../../types/tenant';
import { formatDate } from '../../utils/formatters';

interface ExtendTrialModalProps {
  tenant: Tenant;
  onClose: () => void;
}

export const ExtendTrialModal: React.FC<ExtendTrialModalProps> = ({ tenant, onClose }) => {
  const { extendTenantTrial } = useAdmin();
  const [days, setDays] = useState<number>(14);
  const [note, setNote] = useState<string>('Customer testing hardware & barcode scanner setup');
  const [baseNow] = useState<Date>(() => new Date());

  const currentExpiry = tenant.trialExpiresAt
    ? new Date(tenant.trialExpiresAt)
    : baseNow;
  const calculatedExpiry = new Date(currentExpiry.getTime() + days * 24 * 60 * 60 * 1000);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    extendTenantTrial(tenant.id, days, note);
    onClose();
  };

  return (
    <div className="fixed inset-0 z-50 bg-black/70 backdrop-blur-sm flex items-center justify-center p-4">
      <div className="bg-slate-900 border border-slate-800 rounded-2xl max-w-md w-full p-6 shadow-2xl animate-in fade-in zoom-in-95">
        <div className="flex items-center justify-between pb-3 border-b border-slate-800">
          <div>
            <h3 className="text-base font-bold text-white">Extend Customer Trial</h3>
            <p className="text-xs text-slate-400 mt-0.5">{tenant.name}</p>
          </div>
          <button
            onClick={onClose}
            className="p-1 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="mt-4 space-y-4">
          <div>
            <label className="block text-xs font-semibold text-slate-300 mb-2">
              Select Additional Days
            </label>
            <div className="grid grid-cols-4 gap-2">
              {[7, 14, 30, 60].map((d) => (
                <button
                  key={d}
                  type="button"
                  onClick={() => setDays(d)}
                  className={`py-2 text-xs font-bold rounded-xl border transition-all ${
                    days === d
                      ? 'bg-sky-500/20 text-sky-400 border-sky-500 shadow'
                      : 'bg-slate-800/40 text-slate-400 border-slate-700/60 hover:text-white'
                  }`}
                >
                  +{d} Days
                </button>
              ))}
            </div>
          </div>

          {/* Impact preview */}
          <div className="p-3.5 rounded-xl bg-slate-950/60 border border-slate-800 text-xs space-y-2">
            <div className="flex justify-between text-slate-400">
              <span>Current Trial Expiry:</span>
              <span className="font-semibold text-slate-200">
                {formatDate(tenant.trialExpiresAt || tenant.subscriptionRenewsAt)}
              </span>
            </div>
            <div className="flex justify-between text-slate-400">
              <span>New Trial Expiry:</span>
              <span className="font-bold text-sky-400">
                {formatDate(calculatedExpiry.toISOString())}
              </span>
            </div>
          </div>

          <div>
            <label className="block text-xs font-semibold text-slate-300 mb-1.5">
              Reason Note (Logged in Super Admin Audit Trail)
            </label>
            <textarea
              rows={2}
              value={note}
              onChange={(e) => setNote(e.target.value)}
              className="w-full bg-slate-800/60 border border-slate-700 rounded-xl px-3 py-2 text-xs text-white focus:outline-none focus:border-indigo-500"
              placeholder="e.g. Requested additional time to train cashiers"
            />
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
              className="px-5 py-2 rounded-xl text-xs font-semibold bg-sky-600 hover:bg-sky-500 text-white shadow-lg shadow-sky-600/20 flex items-center space-x-1.5"
            >
              <span>Confirm Trial Extension</span>
              <ArrowRight className="w-3.5 h-3.5" />
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};
