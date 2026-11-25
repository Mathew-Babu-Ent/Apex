import React, { useState } from 'react';
import { Plus, Clock } from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { formatBHD, formatDate } from '../../utils/formatters';
import { CreateCouponModal } from './CreateCouponModal';

export const CouponsView: React.FC = () => {
  const { coupons, toggleCoupon } = useAdmin();
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [renderedAtMs] = useState(() => Date.now());

  return (
    <div className="space-y-6">
      {/* Top Banner */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 flex flex-col md:flex-row md:items-center justify-between gap-4">
        <div>
          <h2 className="text-base font-bold text-white tracking-tight">
            Promotional Coupons & Acquisition Discounts
          </h2>
          <p className="text-xs text-slate-400 mt-0.5">
            Manage vouchers, partnership codes (e.g. Tamkeen), and promotional discounts for Apex B2B tenants
          </p>
        </div>

        <button
          onClick={() => setIsModalOpen(true)}
          className="flex items-center space-x-1.5 px-4 py-2 rounded-xl text-xs font-semibold bg-indigo-600 hover:bg-indigo-500 text-white shadow-md shadow-indigo-600/20 transition-all self-start md:self-auto"
        >
          <Plus className="w-3.5 h-3.5" />
          <span>New Promo Code</span>
        </button>
      </div>

      {/* Coupons Grid */}
      <div className="grid grid-cols-1 md:grid-cols-3 gap-6">
        {coupons.map((c) => {
          const isExpired = new Date(c.validUntil).getTime() < renderedAtMs;
          return (
            <div
              key={c.id}
              className={`bg-slate-900 border rounded-2xl p-6 shadow-sm flex flex-col justify-between transition-all ${
                c.isActive && !isExpired
                  ? 'border-slate-800 hover:border-slate-700'
                  : 'border-slate-800/50 opacity-70 bg-slate-950/40'
              }`}
            >
              <div>
                <div className="flex items-center justify-between mb-3">
                  <div className="flex items-center space-x-2">
                    <span className="font-mono font-black text-sm px-2.5 py-1 rounded-lg bg-indigo-500/15 text-indigo-400 border border-indigo-500/30 tracking-wider">
                      {c.code}
                    </span>
                  </div>

                  <span
                    className={`text-[10px] font-bold uppercase px-2 py-0.5 rounded-full ${
                      c.isActive && !isExpired
                        ? 'bg-emerald-500/15 text-emerald-400 border border-emerald-500/30'
                        : 'bg-slate-800 text-slate-400 border border-slate-700'
                    }`}
                  >
                    {isExpired ? 'Expired' : c.isActive ? 'Active' : 'Disabled'}
                  </span>
                </div>

                <div className="text-2xl font-black text-white font-mono mb-2">
                  {c.discountType === 'PERCENTAGE'
                    ? `${c.discountValue}% OFF`
                    : `${formatBHD(c.discountValue)} OFF`}
                  <span className="text-xs font-normal text-slate-400 ml-1">
                    for {c.durationMonths} months
                  </span>
                </div>

                <p className="text-xs text-slate-400 mb-4">{c.description}</p>

                {/* Usage meter */}
                <div className="space-y-1.5 pt-3 border-t border-slate-800/80 text-xs">
                  <div className="flex justify-between text-slate-400">
                    <span>Redemption Quota:</span>
                    <span className="font-semibold text-slate-200">
                      {c.timesRedeemed} / {c.maxRedemptions}
                    </span>
                  </div>
                  <div className="w-full h-1.5 rounded-full bg-slate-800 overflow-hidden">
                    <div
                      style={{
                        width: `${Math.min(100, (c.timesRedeemed / c.maxRedemptions) * 100)}%`,
                      }}
                      className="h-full bg-indigo-500 rounded-full"
                    />
                  </div>
                </div>

                <div className="text-[11px] text-slate-400 mt-3 flex items-center space-x-1">
                  <Clock className="w-3 h-3" />
                  <span>Valid until {formatDate(c.validUntil)}</span>
                </div>
              </div>

              {/* Action */}
              <div className="mt-5 pt-4 border-t border-slate-800 flex justify-end">
                <button
                  onClick={() => toggleCoupon(c.id)}
                  className={`px-3 py-1.5 rounded-xl text-xs font-semibold border transition-all ${
                    c.isActive
                      ? 'bg-rose-500/10 text-rose-400 border-rose-500/20 hover:bg-rose-500/20'
                      : 'bg-emerald-500/10 text-emerald-400 border-emerald-500/20 hover:bg-emerald-500/20'
                  }`}
                >
                  {c.isActive ? 'Deactivate Code' : 'Reactivate Code'}
                </button>
              </div>
            </div>
          );
        })}
      </div>

      {isModalOpen && <CreateCouponModal onClose={() => setIsModalOpen(false)} />}
    </div>
  );
};
