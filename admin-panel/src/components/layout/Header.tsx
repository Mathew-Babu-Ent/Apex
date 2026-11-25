import React, { useState } from 'react';
import {
  Server,
  RefreshCw,
  Plus,
  ShieldCheck,
  Megaphone,
  LogOut,
} from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';

interface HeaderProps {
  onOpenAddTenant?: () => void;
  onOpenBroadcast?: () => void;
}

export const Header: React.FC<HeaderProps> = ({ onOpenAddTenant, onOpenBroadcast }) => {
  const {
    activeTab,
    apiMode,
    setApiMode,
    backendStatus,
    refreshHealthCheck,
    announcements,
    adminUser,
    isAuthenticated,
    logoutAdmin,
  } = useAdmin();

  const [isRefreshing, setIsRefreshing] = useState(false);

  const handleRefresh = async () => {
    setIsRefreshing(true);
    await refreshHealthCheck();
    setTimeout(() => setIsRefreshing(false), 500);
  };

  const activeAnnouncements = announcements.filter((a) => a.isActive);

  const getTabTitle = () => {
    switch (activeTab) {
      case 'dashboard':
        return 'Executive Dashboard & Financial Health';
      case 'subscriptions':
        return 'Customer Subscriptions & Lifecycle';
      case 'tenants':
        return 'Customer Business Directory (Tenants)';
      case 'plans':
        return 'SaaS Plans, Tiers & Feature Matrix';
      case 'billing':
        return 'Platform Invoices & Receivables';
      case 'coupons':
        return 'Promotional Codes & Subsidies';
      case 'system':
        return 'System Infrastructure & Worker Telemetry';
      case 'releases':
        return 'Desktop Releases & 3-Day Update Lock';
      case 'audit':
        return 'Super Admin Security Audit Log';
      case 'settings':
        return 'Software Owner Platform Configuration';
      default:
        return 'Apex Platform Control Center';
    }
  };

  return (
    <header className="h-16 border-b border-slate-800 bg-slate-900/80 backdrop-blur-md px-6 flex items-center justify-between sticky top-0 z-20">
      {/* Title & Path */}
      <div>
        <h1 className="text-lg font-bold text-white tracking-tight leading-tight">
          {getTabTitle()}
        </h1>
        <p className="text-xs text-slate-400">
          Apex Financial OS & POS &bull; SaaS Control Panel
        </p>
      </div>

      {/* Right controls */}
      <div className="flex items-center space-x-3">
        {/* Environment Mode Switcher */}
        <div className="flex items-center space-x-2 bg-slate-800/80 p-1 rounded-lg border border-slate-700/60 text-xs">
          <button
            onClick={() => setApiMode('MOCK')}
            className={`px-2.5 py-1 rounded-md font-medium transition-all ${
              apiMode === 'MOCK'
                ? 'bg-indigo-600 text-white shadow-sm'
                : 'text-slate-400 hover:text-slate-200'
            }`}
          >
            Local Mock
          </button>
          <button
            onClick={() => setApiMode('LIVE_BACKEND')}
            className={`px-2.5 py-1 rounded-md font-medium transition-all flex items-center space-x-1.5 ${
              apiMode === 'LIVE_BACKEND'
                ? 'bg-indigo-600 text-white shadow-sm'
                : 'text-slate-400 hover:text-slate-200'
            }`}
          >
            <Server className="w-3 h-3" />
            <span>Fastify API</span>
            <span
              className={`w-2 h-2 rounded-full ${
                backendStatus.online ? 'bg-emerald-400 animate-pulse' : 'bg-rose-400'
              }`}
            />
          </button>
        </div>

        {/* Refresh Probe */}
        <button
          onClick={handleRefresh}
          title="Refresh platform telemetry"
          className="p-2 rounded-lg bg-slate-800/60 text-slate-400 hover:text-slate-200 hover:bg-slate-800 border border-slate-700/60 transition-all"
        >
          <RefreshCw className={`w-4 h-4 ${isRefreshing ? 'animate-spin text-indigo-400' : ''}`} />
        </button>

        {/* Broadcast Announcement trigger */}
        {onOpenBroadcast && (
          <button
            onClick={onOpenBroadcast}
            title="Broadcast announcement to all tenant POS registers"
            className="flex items-center space-x-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-amber-500/10 text-amber-400 border border-amber-500/30 hover:bg-amber-500/20 transition-all"
          >
            <Megaphone className="w-3.5 h-3.5" />
            <span>Broadcast</span>
            {activeAnnouncements.length > 0 && (
              <span className="w-2 h-2 rounded-full bg-amber-400" />
            )}
          </button>
        )}

        {/* Quick Add Tenant */}
        {onOpenAddTenant && (
          <button
            onClick={onOpenAddTenant}
            className="flex items-center space-x-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold bg-indigo-600 hover:bg-indigo-500 text-white shadow-md shadow-indigo-600/20 transition-all"
          >
            <Plus className="w-3.5 h-3.5" />
            <span>New Customer</span>
          </button>
        )}

        {/* Owner Profile Badge */}
        <div className="flex items-center space-x-2 pl-2 border-l border-slate-800">
          <div className="w-8 h-8 rounded-full bg-gradient-to-tr from-amber-500 to-indigo-600 flex items-center justify-center font-bold text-xs text-white shadow-sm ring-1 ring-white/10">
            {(adminUser?.fullName || 'SO')
              .split(' ')
              .map((p) => p[0])
              .join('')
              .slice(0, 2)
              .toUpperCase()}
          </div>
          <div className="hidden md:block text-left">
            <div className="text-xs font-semibold text-slate-200">
              {adminUser?.fullName || 'Software Owner'}
            </div>
            <div className="text-[10px] text-emerald-400 flex items-center space-x-1">
              <ShieldCheck className="w-2.5 h-2.5" />
              <span>{adminUser?.isMfaEnabled ? 'Super Admin (MFA)' : 'Super Admin'}</span>
            </div>
          </div>
          {apiMode === 'LIVE_BACKEND' && isAuthenticated && (
            <button
              type="button"
              onClick={logoutAdmin}
              title="Sign out of Control Room"
              className="ml-1 p-1.5 rounded-lg bg-slate-800 hover:bg-rose-500/20 text-slate-400 hover:text-rose-300 border border-slate-700 transition-all"
            >
              <LogOut className="w-3.5 h-3.5" />
            </button>
          )}
        </div>
      </div>
    </header>
  );
};
