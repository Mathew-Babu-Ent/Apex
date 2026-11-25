import React from 'react';
import {
  LayoutDashboard,
  CreditCard,
  Building2,
  Layers,
  Receipt,
  TicketPercent,
  Activity,
  ShieldAlert,
  Settings,
  Sparkles,
  Rocket,
} from 'lucide-react';
import { useAdmin, NavigationTab } from '../../context/adminContextShared';

interface NavItem {
  id: NavigationTab;
  label: string;
  icon: React.ComponentType<{ className?: string }>;
  badge?: string | number;
}

export const Sidebar: React.FC = () => {
  const { activeTab, setActiveTab, tenants, invoices } = useAdmin();

  const overdueInvoicesCount = invoices.filter((i) => i.status === 'OVERDUE').length;
  const trialTenantsCount = tenants.filter((t) => t.status === 'TRIAL').length;

  const navItems: NavItem[] = [
    { id: 'dashboard', label: 'Executive Overview', icon: LayoutDashboard },
    {
      id: 'subscriptions',
      label: 'Subscriptions',
      icon: CreditCard,
      badge: trialTenantsCount > 0 ? `${trialTenantsCount} Trials` : undefined,
    },
    { id: 'tenants', label: 'Customer Accounts', icon: Building2, badge: tenants.length },
    { id: 'plans', label: 'Plans & Pricing', icon: Layers },
    {
      id: 'billing',
      label: 'Billing & Invoices',
      icon: Receipt,
      badge: overdueInvoicesCount > 0 ? `${overdueInvoicesCount} Overdue` : undefined,
    },
    { id: 'coupons', label: 'Promo Coupons', icon: TicketPercent },
    { id: 'system', label: 'Platform Health', icon: Activity },
    { id: 'releases', label: 'Releases & 3-Day Lock', icon: Rocket },
    { id: 'audit', label: 'Audit Trail', icon: ShieldAlert },
    { id: 'settings', label: 'Owner Settings', icon: Settings },
  ];

  return (
    <aside className="w-64 bg-slate-900 border-r border-slate-800 flex flex-col shrink-0 min-h-screen">
      {/* Brand & Software Owner Header */}
      <div className="p-5 border-b border-slate-800/80 flex items-center justify-between">
        <div className="flex items-center space-x-3">
          <div className="w-10 h-10 rounded-xl bg-gradient-to-tr from-indigo-600 via-indigo-500 to-cyan-400 flex items-center justify-center shadow-lg shadow-indigo-500/20">
            <Sparkles className="w-5 h-5 text-white" />
          </div>
          <div>
            <div className="flex items-center space-x-1.5">
              <span className="font-bold text-white tracking-tight text-lg">Apex</span>
              <span className="text-[10px] uppercase font-bold tracking-wider px-1.5 py-0.5 rounded bg-indigo-500/20 text-indigo-400 border border-indigo-500/30">
                HQ
              </span>
            </div>
            <p className="text-xs text-slate-400 font-medium">Software Owner Portal</p>
          </div>
        </div>
      </div>

      {/* Navigation Links */}
      <div className="flex-1 py-4 px-3 space-y-1 overflow-y-auto">
        <div className="px-3 pb-2 text-[11px] font-semibold uppercase tracking-wider text-slate-400">
          Core Management
        </div>

        {navItems.slice(0, 6).map((item) => {
          const Icon = item.icon;
          const isActive = activeTab === item.id;
          return (
            <button
              key={item.id}
              onClick={() => setActiveTab(item.id)}
              className={`w-full flex items-center justify-between px-3 py-2.5 rounded-lg text-sm font-medium transition-all ${
                isActive
                  ? 'bg-indigo-600/15 text-indigo-400 border border-indigo-500/30 shadow-sm'
                  : 'text-slate-400 hover:text-slate-200 hover:bg-slate-800/60'
              }`}
            >
              <div className="flex items-center space-x-3">
                <Icon className={`w-4 h-4 ${isActive ? 'text-indigo-400' : 'text-slate-400'}`} />
                <span>{item.label}</span>
              </div>
              {item.badge !== undefined && (
                <span
                  className={`text-[11px] px-2 py-0.5 rounded-full font-semibold ${
                    String(item.badge).includes('Overdue')
                      ? 'bg-rose-500/20 text-rose-400 border border-rose-500/30'
                      : String(item.badge).includes('Trial')
                      ? 'bg-sky-500/20 text-sky-400 border border-sky-500/30'
                      : 'bg-slate-800 text-slate-400'
                  }`}
                >
                  {item.badge}
                </span>
              )}
            </button>
          );
        })}

        <div className="pt-5 px-3 pb-2 text-[11px] font-semibold uppercase tracking-wider text-slate-400">
          Operations & Control
        </div>

        {navItems.slice(6).map((item) => {
          const Icon = item.icon;
          const isActive = activeTab === item.id;
          return (
            <button
              key={item.id}
              onClick={() => setActiveTab(item.id)}
              className={`w-full flex items-center justify-between px-3 py-2.5 rounded-lg text-sm font-medium transition-all ${
                isActive
                  ? 'bg-indigo-600/15 text-indigo-400 border border-indigo-500/30 shadow-sm'
                  : 'text-slate-400 hover:text-slate-200 hover:bg-slate-800/60'
              }`}
            >
              <div className="flex items-center space-x-3">
                <Icon className={`w-4 h-4 ${isActive ? 'text-indigo-400' : 'text-slate-400'}`} />
                <span>{item.label}</span>
              </div>
            </button>
          );
        })}
      </div>

      {/* Target Market Footnote */}
      <div className="p-4 border-t border-slate-800/80 bg-slate-950/40">
        <div className="flex items-center justify-between text-xs text-slate-400 mb-1.5">
          <span>Target Market</span>
          <span className="font-semibold text-slate-300">Kingdom of Bahrain</span>
        </div>
        <div className="flex items-center justify-between text-xs text-slate-400">
          <span>Tax Standard</span>
          <span className="font-semibold text-slate-300">NBR 10% VAT</span>
        </div>
      </div>
    </aside>
  );
};
