import React, { useState } from 'react';
import { X, CheckCircle2 } from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { SaaSInvoice } from '../../types/invoice';
import { formatBHD } from '../../utils/formatters';

interface RecordPaymentModalProps {
  invoice: SaaSInvoice;
  onClose: () => void;
}

export const RecordPaymentModal: React.FC<RecordPaymentModalProps> = ({ invoice, onClose }) => {
  const { markInvoicePaid } = useAdmin();

  const [method, setMethod] = useState<SaaSInvoice['paymentMethod']>('BENEFIT_PAY');
  const [reference, setReference] = useState(() => `BEN-${Math.floor(10000000 + Math.random() * 90000000)}`);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    markInvoicePaid(invoice.id, method, reference);
    onClose();
  };

  return (
    <div className="fixed inset-0 z-50 bg-black/70 backdrop-blur-sm flex items-center justify-center p-4">
      <div className="bg-slate-900 border border-slate-800 rounded-2xl max-w-md w-full p-6 shadow-2xl animate-in fade-in zoom-in-95">
        <div className="flex items-center justify-between pb-3 border-b border-slate-800">
          <div>
            <h3 className="text-base font-bold text-white">Record Invoice Payment</h3>
            <p className="text-xs text-slate-400 mt-0.5">{invoice.invoiceNumber}</p>
          </div>
          <button
            onClick={onClose}
            className="p-1 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="mt-4 space-y-4 text-xs">
          <div className="p-3.5 rounded-xl bg-slate-950/60 border border-slate-800">
            <div className="text-slate-400 text-[11px]">Customer & Amount Due</div>
            <div className="font-bold text-white text-sm mt-0.5">{invoice.tenantName}</div>
            <div className="text-xl font-black text-indigo-400 font-mono mt-1">
              {formatBHD(invoice.totalBHD)}
            </div>
          </div>

          <div>
            <label className="block font-semibold text-slate-300 mb-1.5">
              Select Settlement Method
            </label>
            <div className="grid grid-cols-3 gap-2">
              {[
                { id: 'BENEFIT_PAY', label: 'BenefitPay' },
                { id: 'BANK_TRANSFER', label: 'Bank Wire' },
                { id: 'CREDIT_CARD', label: 'Credit Card' },
              ].map((m) => (
                <button
                  key={m.id}
                  type="button"
                  onClick={() => {
                    setMethod(m.id as any);
                    if (m.id === 'BENEFIT_PAY') {
                      setReference(`BEN-${Math.floor(10000000 + Math.random() * 90000000)}`);
                    } else if (m.id === 'BANK_TRANSFER') {
                      setReference(`TRF-${Math.floor(100000 + Math.random() * 900000)}`);
                    } else {
                      setReference(`AUTH-${Math.floor(100000 + Math.random() * 900000)}`);
                    }
                  }}
                  className={`py-2 px-1 text-center font-bold rounded-xl border transition-all ${
                    method === m.id
                      ? 'bg-indigo-600/20 text-indigo-300 border-indigo-500 shadow'
                      : 'bg-slate-800/40 text-slate-400 border-slate-700/60 hover:text-white'
                  }`}
                >
                  {m.label}
                </button>
              ))}
            </div>
          </div>

          <div>
            <label className="block font-semibold text-slate-300 mb-1">
              Payment Gateway Reference / Auth Code
            </label>
            <input
              type="text"
              required
              value={reference}
              onChange={(e) => setReference(e.target.value)}
              className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono focus:outline-none focus:border-indigo-500"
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
              className="px-5 py-2 rounded-xl text-xs font-semibold bg-emerald-600 hover:bg-emerald-500 text-white shadow-lg shadow-emerald-600/20 flex items-center space-x-1.5"
            >
              <CheckCircle2 className="w-3.5 h-3.5" />
              <span>Confirm & Mark Paid</span>
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};
