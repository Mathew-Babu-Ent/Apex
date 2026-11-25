import React, { useState } from 'react';
import { AdminProvider } from './context/AdminContext';
import { useAdmin } from './context/adminContextShared';
import { Sidebar } from './components/layout/Sidebar';
import { Header } from './components/layout/Header';
import { NotificationToast } from './components/layout/NotificationToast';

import { DashboardView } from './components/dashboard/DashboardView';
import { SubscriptionsView } from './components/subscriptions/SubscriptionsView';
import { TenantsView } from './components/tenants/TenantsView';
import { PlansView } from './components/plans/PlansView';
import { BillingInvoicesView } from './components/billing/BillingInvoicesView';
import { CouponsView } from './components/coupons/CouponsView';
import { SystemHealthView } from './components/system/SystemHealthView';
import { ReleasesView } from './components/releases/ReleasesView';
import { AuditLogsView } from './components/audit/AuditLogsView';
import { SettingsView } from './components/settings/SettingsView';
import { AdminLoginView } from './components/auth/AdminLoginView';

import { AddTenantModal } from './components/tenants/AddTenantModal';
import { BroadcastBannerModal } from './components/system/BroadcastBannerModal';

const AdminPanelContent: React.FC = () => {
  const { activeTab, apiMode, isAuthenticated } = useAdmin();
  const [isAddTenantOpen, setIsAddTenantOpen] = useState(false);
  const [isBroadcastOpen, setIsBroadcastOpen] = useState(false);

  if (apiMode === 'LIVE_BACKEND' && !isAuthenticated) {
    return (
      <>
        <AdminLoginView />
        <NotificationToast />
      </>
    );
  }

  const renderActiveView = () => {
    switch (activeTab) {
      case 'dashboard':
        return <DashboardView onOpenAddTenant={() => setIsAddTenantOpen(true)} />;
      case 'subscriptions':
        return <SubscriptionsView />;
      case 'tenants':
        return (
          <TenantsView
            isAddModalOpen={isAddTenantOpen}
            setIsAddModalOpen={setIsAddTenantOpen}
          />
        );
      case 'plans':
        return <PlansView />;
      case 'billing':
        return <BillingInvoicesView />;
      case 'coupons':
        return <CouponsView />;
      case 'system':
        return <SystemHealthView />;
      case 'releases':
        return <ReleasesView />;
      case 'audit':
        return <AuditLogsView />;
      case 'settings':
        return <SettingsView />;
      default:
        return <DashboardView onOpenAddTenant={() => setIsAddTenantOpen(true)} />;
    }
  };

  return (
    <div className="flex min-h-screen bg-slate-950 text-slate-100 font-sans antialiased selection:bg-indigo-500 selection:text-white">
      {/* Left Sidebar */}
      <Sidebar />

      {/* Main Content Area */}
      <div className="flex-1 flex flex-col min-w-0">
        <Header
          onOpenAddTenant={() => setIsAddTenantOpen(true)}
          onOpenBroadcast={() => setIsBroadcastOpen(true)}
        />

        <main className="flex-1 p-6 lg:p-8 overflow-y-auto max-w-7xl w-full mx-auto">
          {renderActiveView()}
        </main>
      </div>

      {/* Notification Toast Layer */}
      <NotificationToast />

      {/* Global Quick Modals */}
      {isAddTenantOpen && (
        <AddTenantModal onClose={() => setIsAddTenantOpen(false)} />
      )}

      {isBroadcastOpen && (
        <BroadcastBannerModal onClose={() => setIsBroadcastOpen(false)} />
      )}
    </div>
  );
};

export default function App() {
  return (
    <AdminProvider>
      <AdminPanelContent />
    </AdminProvider>
  );
}
