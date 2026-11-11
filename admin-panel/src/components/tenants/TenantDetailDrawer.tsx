import React from 'react';
import {
  X,
  HardDrive,
  Users,
  Store,
  Monitor,
  ExternalLink,
} from 'lucide-react';
import { useAdmin } from '../../context/AdminContext';
import { Tenant } from '../../types/tenant';
import { formatBHD, formatDate, formatDateTime, getStatusBadgeClass } from '../../utils/formatters';

interface TenantDetailDrawerProps {
  tenant: Tenant;
  onClose: () => void;
  onChangePlan: () => void;
  onExtendTrial: () => void;
}

export const TenantDetailDrawer: React.FC<TenantDetailDrawerProps> = ({
  tenant,
  onClose,
  onChangePlan,
  onExtendTrial,
}) => {
  const { toggleTenantFeature, suspendTenant, reactivateTenant, showToast } = useAdmin();

  const handleToggle = (key: keyof Tenant['featureFlags']) => {
    toggleTenantFeature(tenant.id, key, !tenant.featureFlags[key]);
  };

  const handleImpersonate = () => {
    showToast(
      `Support diagnostics session generated for ${tenant.name}`,
      'info',
      `Simulated single-use token: APX_SUP_${Math.random().toString(36).substring(2, 10).toUpperCase()}`
    );
  };

  return (
    <div className="fixed inset-0 z-50 overflow-hidden bg-black/60 backdrop-blur-sm flex justify-end">
      <div className="w-full max-w-xl bg-slate-900 border-l border-slate-800 h-full shadow-2xl flex flex-col animate-in slide-in-from-right duration-200">
        {/* Drawer Header */}
        <div className="p-6 border-b border-slate-800 flex items-center justify-between bg-slate-950/40">
          <div className="flex items-center space-x-3">
            <div className="w-12 h-12 rounded-2xl bg-indigo-600/20 border border-indigo-500/30 flex items-center justify-center font-bold text-indigo-400 text-lg">
              {tenant.name.substring(0, 2).toUpperCase()}
            </div>
            <div>
              <div className="flex items-center space-x-2">
                <h3 className="font-bold text-white text-base leading-tight">{tenant.name}</h3>
                <span
                  className={`text-[10px] uppercase font-bold px-2 py-0.5 rounded-full ${getStatusBadgeClass(
                    tenant.status
                  )}`}
                >
                  {tenant.status}
                </span>
              </div>
              <p className="text-xs text-slate-400 mt-0.5">
                CR: <span className="text-slate-300 font-mono">{tenant.crNumber}</span> &bull; VAT:{' '}
                <span className="text-slate-300 font-mono">{tenant.vatNumber}</span>
              </p>
            </div>
          </div>

          <button
            onClick={onClose}
            className="p-1.5 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800 transition-colors"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        {/* Drawer Scrollable Content */}
        <div className="flex-1 overflow-y-auto p-6 space-y-6 text-xs">
          {/* Quick Support Actions */}
          <div className="flex items-center space-x-2">
            <button
              onClick={handleImpersonate}
              className="flex-1 flex items-center justify-center space-x-1.5 py-2 rounded-xl font-semibold bg-slate-800 hover:bg-slate-700 text-slate-200 border border-slate-700/80 transition-all"
            >
              <ExternalLink className="w-3.5 h-3.5 text-indigo-400" />
              <span>Diagnostic Support Login</span>
            </button>

            {tenant.status === 'SUSPENDED' ? (
              <button
                onClick={() => reactivateTenant(tenant.id)}
                className="px-4 py-2 rounded-xl font-semibold bg-emerald-600/20 text-emerald-300 border border-emerald-500/30 hover:bg-emerald-600/30 transition-all"
              >
                Reactivate Tenant
              </button>
            ) : (
              <button
                onClick={() =>
                  suspendTenant(tenant.id, 'Suspended by admin via tenant inspection panel')
                }
                className="px-4 py-2 rounded-xl font-semibold bg-rose-500/10 text-rose-400 border border-rose-500/30 hover:bg-rose-500/20 transition-all"
              >
                Suspend Access
              </button>
            )}
          </div>

          {/* Subscription Overview Card */}
          <div className="p-4 rounded-2xl bg-slate-800/40 border border-slate-800 space-y-3">
            <div className="flex items-center justify-between">
              <span className="text-xs uppercase font-semibold tracking-wider text-slate-400">
                Subscription Plan & Lifecycle
              </span>
              <button
                onClick={onChangePlan}
                className="text-xs font-semibold text-indigo-400 hover:text-indigo-300"
              >
                Change Plan &rarr;
              </button>
            </div>

            <div className="grid grid-cols-2 gap-3 pt-1">
              <div>
                <div className="text-slate-400 text-[11px]">Active Plan</div>
                <div className="font-bold text-white text-sm mt-0.5">{tenant.planName}</div>
              </div>
              <div>
                <div className="text-slate-400 text-[11px]">Billing Term</div>
                <div className="font-semibold text-slate-200 mt-0.5">
                  {tenant.billingCycle === 'ANNUAL' ? 'Annual (Upfront)' : 'Monthly'}
                </div>
              </div>
              <div>
                <div className="text-slate-400 text-[11px]">Customer Since</div>
                <div className="text-slate-200 mt-0.5">{formatDate(tenant.subscriptionStartedAt)}</div>
              </div>
              <div>
                <div className="text-slate-400 text-[11px]">Next Renewal Date</div>
                <div className="text-slate-200 mt-0.5">{formatDate(tenant.subscriptionRenewsAt)}</div>
              </div>
            </div>

            {tenant.status === 'TRIAL' && (
              <div className="pt-2 border-t border-slate-700/60 flex items-center justify-between">
                <span className="text-sky-400 font-medium">
                  Trial Expires: {formatDate(tenant.trialExpiresAt)}
                </span>
                <button
                  onClick={onExtendTrial}
                  className="px-2.5 py-1 rounded-lg text-[11px] font-semibold bg-sky-500/20 text-sky-300 border border-sky-500/30 hover:bg-sky-500/30"
                >
                  +Extend Free Trial
                </button>
              </div>
            )}
          </div>

          {/* Usage Telemetry Quotas */}
          <div className="space-y-3">
            <h4 className="text-xs uppercase font-semibold tracking-wider text-slate-400">
              Live Usage Quotas & Limits
            </h4>

            <div className="grid grid-cols-2 sm:grid-cols-4 gap-2.5">
              <div className="p-3 rounded-xl bg-slate-800/30 border border-slate-800">
                <div className="flex items-center space-x-1.5 text-slate-400 text-[11px] mb-1">
                  <Users className="w-3.5 h-3.5 text-indigo-400" />
                  <span>Users</span>
                </div>
                <div className="font-bold text-white text-sm">
                  {tenant.usage.currentUsers}{' '}
                  <span className="text-slate-500 text-xs font-normal">/ {tenant.limits.maxUsers}</span>
                </div>
              </div>

              <div className="p-3 rounded-xl bg-slate-800/30 border border-slate-800">
                <div className="flex items-center space-x-1.5 text-slate-400 text-[11px] mb-1">
                  <Store className="w-3.5 h-3.5 text-cyan-400" />
                  <span>Branches</span>
                </div>
                <div className="font-bold text-white text-sm">
                  {tenant.usage.currentBranches}{' '}
                  <span className="text-slate-500 text-xs font-normal">/ {tenant.limits.maxBranches}</span>
                </div>
              </div>

              <div className="p-3 rounded-xl bg-slate-800/30 border border-slate-800">
                <div className="flex items-center space-x-1.5 text-slate-400 text-[11px] mb-1">
                  <Monitor className="w-3.5 h-3.5 text-emerald-400" />
                  <span>POS Terminals</span>
                </div>
                <div className="font-bold text-white text-sm">
                  {tenant.usage.currentPosRegisters}{' '}
                  <span className="text-slate-500 text-xs font-normal">/ {tenant.limits.maxPosRegisters}</span>
                </div>
              </div>

              <div className="p-3 rounded-xl bg-slate-800/30 border border-slate-800">
                <div className="flex items-center space-x-1.5 text-slate-400 text-[11px] mb-1">
                  <HardDrive className="w-3.5 h-3.5 text-amber-400" />
                  <span>Storage</span>
                </div>
                <div className="font-bold text-white text-sm">
                  {(tenant.usage.storageUsedMb / 1024).toFixed(1)} GB{' '}
                  <span className="text-slate-500 text-xs font-normal">/ {(tenant.limits.storageMb / 1024).toFixed(0)} GB</span>
                </div>
              </div>
            </div>

            <div className="p-3 rounded-xl bg-slate-800/30 border border-slate-800 flex items-center justify-between">
              <div>
                <span className="text-slate-400 text-[11px] block">Monthly Transaction Throughput</span>
                <span className="font-bold text-white text-sm">
                  {tenant.usage.monthlyTransactions.toLocaleString()} orders &bull;{' '}
                  {formatBHD(tenant.usage.monthlyVolumeBHD)}
                </span>
              </div>
              <div className="text-right text-[11px] text-emerald-400 font-semibold">
                Within Plan Quota
              </div>
            </div>
          </div>

          {/* Feature Flags Override */}
          <div className="space-y-3">
            <h4 className="text-xs uppercase font-semibold tracking-wider text-slate-400 flex items-center justify-between">
              <span>Tenant Feature Entitlements & Toggles</span>
              <span className="text-[10px] text-slate-400 lowercase font-normal">(Instant Override)</span>
            </h4>

            <div className="space-y-2">
              {[
                { key: 'posEngine', label: 'POS Engine & Drawer Shift Reconciliations' },
                { key: 'inventoryAvco', label: 'Real-time Moving AVCO Cost Tracking' },
                { key: 'nbrTaxInvoicing', label: 'NBR Compliant Tax Invoicing (Bahrain 10% VAT)' },
                { key: 'whatsappOutbox', label: 'WhatsApp / Email Outbox Receipts Dispatch' },
                { key: 'financialReports', label: 'General Ledger Financial Reports (P&L, Balance Sheet)' },
                { key: 'multiBranch', label: 'Multi-Branch & Warehouse Consolidation' },
                { key: 'customRbac', label: 'Discord-Style Custom Dynamic RBAC Roles' },
                { key: 'apiAccess', label: 'Direct External API & Webhooks Access' },
                { key: 'aiFinancialInsights', label: 'AI Cash Flow & Smart Inventory Forecasting' },
              ].map(({ key, label }) => {
                const isEnabled = !!tenant.featureFlags[key as keyof Tenant['featureFlags']];
                return (
                  <div
                    key={key}
                    className="flex items-center justify-between p-2.5 rounded-xl bg-slate-800/30 border border-slate-800 hover:border-slate-700 transition-all"
                  >
                    <span className="text-slate-300 font-medium">{label}</span>
                    <button
                      type="button"
                      onClick={() => handleToggle(key as keyof Tenant['featureFlags'])}
                      className={`w-10 h-5 rounded-full p-0.5 transition-colors ${
                        isEnabled ? 'bg-indigo-600' : 'bg-slate-700'
                      }`}
                    >
                      <div
                        className={`w-4 h-4 rounded-full bg-white transition-transform ${
                          isEnabled ? 'translate-x-5' : 'translate-x-0'
                        }`}
                      />
                    </button>
                  </div>
                );
              })}
            </div>
          </div>

          {/* Contact & Location Profile */}
          <div className="p-4 rounded-2xl bg-slate-800/40 border border-slate-800 space-y-2.5">
            <h4 className="text-xs uppercase font-semibold tracking-wider text-slate-400 mb-2">
              Business & Billing Address
            </h4>
            <div className="grid grid-cols-2 gap-2 text-slate-300">
              <div>
                <span className="text-slate-500 text-[11px] block">Contact Person</span>
                <span className="font-semibold">{tenant.contactPerson}</span>
              </div>
              <div>
                <span className="text-slate-500 text-[11px] block">Owner Email</span>
                <span className="font-semibold">{tenant.email}</span>
              </div>
              <div>
                <span className="text-slate-500 text-[11px] block">Phone</span>
                <span className="font-semibold">{tenant.phone}</span>
              </div>
              <div>
                <span className="text-slate-500 text-[11px] block">Location</span>
                <span className="font-semibold">
                  {tenant.address}, {tenant.city}
                </span>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
};
