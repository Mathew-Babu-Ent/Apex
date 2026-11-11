import React, { createContext, useContext, useState, useEffect, useMemo, ReactNode } from 'react';
import { Tenant, SubscriptionStatus, BillingCycle } from '../types/tenant';
import { SubscriptionPlan } from '../types/subscription';
import { SaaSInvoice } from '../types/invoice';
import { Coupon } from '../types/coupon';
import { SystemHealthMetric, BroadcastAnnouncement, AdminAuditLog } from '../types/system';
import { SaaSMetrics, RevenueTrendPoint } from '../types/analytics';
import { StorageService } from '../services/storageService';
import { ApiService } from '../services/apiService';
import { AppRelease, PlatformAdminUser, ReleaseSeverity } from '../types/release';

export type NavigationTab =
  | 'dashboard'
  | 'subscriptions'
  | 'tenants'
  | 'plans'
  | 'billing'
  | 'coupons'
  | 'system'
  | 'releases'
  | 'audit'
  | 'settings';

export interface ToastMessage {
  id: string;
  title: string;
  message?: string;
  type: 'success' | 'error' | 'info' | 'warning';
}

interface AdminContextType {
  activeTab: NavigationTab;
  setActiveTab: (tab: NavigationTab) => void;
  tenants: Tenant[];
  plans: SubscriptionPlan[];
  invoices: SaaSInvoice[];
  coupons: Coupon[];
  systemHealth: SystemHealthMetric[];
  announcements: BroadcastAnnouncement[];
  auditLogs: AdminAuditLog[];
  metrics: SaaSMetrics;
  revenueTrends: RevenueTrendPoint[];
  apiMode: 'MOCK' | 'LIVE_BACKEND';
  setApiMode: (mode: 'MOCK' | 'LIVE_BACKEND') => void;
  backendUrl: string;
  setBackendUrl: (url: string) => void;
  adminApiKey: string;
  setAdminApiKey: (key: string) => void;
  adminUser: PlatformAdminUser | null;
  adminToken: string;
  isAuthenticated: boolean;
  loginAdmin: (
    email: string,
    password: string,
    totpCode?: string
  ) => Promise<{ success: boolean; error?: string }>;
  logoutAdmin: () => void;
  setAdminMfaEnabled: (enabled: boolean) => void;
  releases: AppRelease[];
  refreshReleases: () => Promise<void>;
  publishRelease: (payload: {
    platform: 'windows' | 'macos' | 'web';
    version: string;
    minRequiredVersion?: string;
    severity: ReleaseSeverity;
    graceHours: number;
    downloadUrl: string;
    sha256: string;
    signature?: string;
    releaseNotes?: string;
  }) => Promise<void>;
  setReleaseStatus: (releaseId: string, isActive: boolean) => Promise<void>;
  backendStatus: { online: boolean; message: string; latencyMs?: number };
  toasts: ToastMessage[];
  showToast: (title: string, type?: ToastMessage['type'], message?: string) => void;
  dismissToast: (id: string) => void;

  // Tenant / Subscription Actions
  addTenant: (tenant: Omit<Tenant, 'id' | 'createdAt' | 'lastActiveAt' | 'usage'>) => void;
  updateTenant: (tenantId: string, updates: Partial<Tenant>) => void;
  changeTenantPlan: (tenantId: string, newPlanId: string, billingCycle: BillingCycle) => void;
  extendTenantTrial: (tenantId: string, additionalDays: number, note?: string) => void;
  suspendTenant: (tenantId: string, reason: string) => void;
  reactivateTenant: (tenantId: string) => void;
  toggleTenantFeature: (tenantId: string, featureKey: keyof Tenant['featureFlags'], value: boolean) => void;

  // Plan Actions
  updatePlan: (planId: string, updates: Partial<SubscriptionPlan>) => void;
  addPlan: (newPlan: SubscriptionPlan) => void;

  // Invoices & Billing Actions
  markInvoicePaid: (invoiceId: string, method: SaaSInvoice['paymentMethod'], reference?: string) => void;
  createInvoice: (invoice: SaaSInvoice) => void;

  // Coupons
  addCoupon: (coupon: Coupon) => void;
  toggleCoupon: (couponId: string) => void;

  // Announcements & Health
  addAnnouncement: (announcement: Omit<BroadcastAnnouncement, 'id' | 'createdAt'>) => void;
  toggleAnnouncement: (id: string) => void;
  refreshHealthCheck: () => Promise<void>;
  resetToDefaults: () => void;
  purgeDemoData: () => Promise<void>;
}

const AdminContext = createContext<AdminContextType | undefined>(undefined);

export const AdminProvider: React.FC<{ children: ReactNode }> = ({ children }) => {
  const [activeTab, setActiveTab] = useState<NavigationTab>('dashboard');
  const [tenants, setTenants] = useState<Tenant[]>(() => StorageService.getTenants());
  const [plans, setPlans] = useState<SubscriptionPlan[]>(() => StorageService.getPlans());
  const [invoices, setInvoices] = useState<SaaSInvoice[]>(() => StorageService.getInvoices());
  const [coupons, setCoupons] = useState<Coupon[]>(() => StorageService.getCoupons());
  const [systemHealth, setSystemHealth] = useState<SystemHealthMetric[]>(() => StorageService.getSystemHealth());
  const [announcements, setAnnouncements] = useState<BroadcastAnnouncement[]>(() => StorageService.getAnnouncements());
  const [auditLogs, setAuditLogs] = useState<AdminAuditLog[]>(() => StorageService.getAuditLogs());
  const [revenueTrends, setRevenueTrends] = useState<RevenueTrendPoint[]>(() => StorageService.getRevenueTrends());

  const [apiMode, setApiModeState] = useState<'MOCK' | 'LIVE_BACKEND'>(() => StorageService.getApiMode());
  const [backendUrl, setBackendUrlState] = useState<string>(() => StorageService.getBackendUrl());
  const [adminApiKey, setAdminApiKeyState] = useState<string>(() => StorageService.getAdminApiKey());
  const [adminToken, setAdminTokenState] = useState<string>(() => StorageService.getAdminToken());
  const [adminUser, setAdminUserState] = useState<PlatformAdminUser | null>(() =>
    StorageService.getAdminUser<PlatformAdminUser>()
  );
  const [releases, setReleases] = useState<AppRelease[]>([]);
  const isAuthenticated = Boolean(adminToken || adminApiKey);
  const [backendStatus, setBackendStatus] = useState<{ online: boolean; message: string; latencyMs?: number }>({
    online: false,
    message: 'Checking...',
  });

  const [toasts, setToasts] = useState<ToastMessage[]>([]);

  // Toast Helper
  const showToast = (title: string, type: ToastMessage['type'] = 'info', message?: string) => {
    const id = `toast_${Date.now()}_${Math.random().toString(36).substring(2, 6)}`;
    setToasts((prev) => [...prev, { id, title, message, type }]);
    setTimeout(() => {
      setToasts((current) => current.filter((t) => t.id !== id));
    }, 4000);
  };

  const dismissToast = (id: string) => {
    setToasts((current) => current.filter((t) => t.id !== id));
  };

  const setApiMode = (mode: 'MOCK' | 'LIVE_BACKEND') => {
    setApiModeState(mode);
    StorageService.setApiMode(mode);
    showToast(`Environment switched to ${mode === 'MOCK' ? 'Mock Storage' : 'Fastify Live Backend'}`, 'info');
  };

  const setBackendUrl = (url: string) => {
    const normalized = StorageService.getBackendUrl();
    StorageService.setBackendUrl(url);
    setBackendUrlState(StorageService.getBackendUrl() || normalized);
  };

  const setAdminApiKey = (key: string) => {
    StorageService.setAdminApiKey(key);
    setAdminApiKeyState(StorageService.getAdminApiKey());
  };

  const refreshReleases = async () => {
    if (apiMode !== 'LIVE_BACKEND' || !isAuthenticated) {
      setReleases([]);
      return;
    }
    const list = await ApiService.fetchReleases();
    setReleases(list);
  };

  const loginAdmin = async (email: string, password: string, totpCode?: string) => {
    const res = await ApiService.loginAdmin(email, password, totpCode);
    if (!res.success || !res.token || !res.admin) {
      return { success: false, error: res.error || 'Authentication failed' };
    }
    StorageService.setAdminToken(res.token);
    StorageService.setAdminUser(res.admin);
    setAdminTokenState(res.token);
    setAdminUserState(res.admin);
    showToast(`Welcome back, ${res.admin.fullName}`, 'success');
    const [liveTenants, liveReleases] = await Promise.all([
      ApiService.fetchTenants(),
      ApiService.fetchReleases(),
    ]);
    setTenants(liveTenants);
    setReleases(liveReleases);
    return { success: true };
  };

  const logoutAdmin = () => {
    StorageService.clearAdminSession();
    setAdminTokenState('');
    setAdminUserState(null);
    setAdminApiKeyState('');
    setReleases([]);
    showToast('Signed out of Control Room', 'info');
  };

  const setAdminMfaEnabled = (enabled: boolean) => {
    setAdminUserState((prev) => {
      if (!prev) return prev;
      const updated = { ...prev, isMfaEnabled: enabled };
      StorageService.setAdminUser(updated);
      return updated;
    });
  };

  const publishRelease = async (payload: {
    platform: 'windows' | 'macos' | 'web';
    version: string;
    minRequiredVersion?: string;
    severity: ReleaseSeverity;
    graceHours: number;
    downloadUrl: string;
    sha256: string;
    signature?: string;
    releaseNotes?: string;
  }) => {
    const res = await ApiService.publishRelease(payload);
    if (!res.success) {
      showToast('Failed to publish release', 'error', res.error);
      return;
    }
    showToast(`Published v${payload.version} (${payload.severity})`, 'success');
    await refreshReleases();
  };

  const setReleaseStatus = async (releaseId: string, isActive: boolean) => {
    const ok = await ApiService.setReleaseStatus(releaseId, isActive);
    if (!ok) {
      showToast('Unable to update release status', 'error');
      return;
    }
    showToast(isActive ? 'Release reactivated' : 'Release deactivated', 'info');
    await refreshReleases();
  };

  // Check Backend Status and Sync Tenants & Releases
  useEffect(() => {
    const checkAndSync = async () => {
      const res = await ApiService.testBackendHealth();
      setBackendStatus({
        online: res.online,
        message: res.message || '',
        latencyMs: res.latencyMs,
      });

      if (res.online && apiMode === 'LIVE_BACKEND' && isAuthenticated) {
        const [liveTenants, liveReleases] = await Promise.all([
          ApiService.fetchTenants(),
          ApiService.fetchReleases(),
        ]);
        setTenants(liveTenants);
        setReleases(liveReleases);
      }
    };
    checkAndSync();
    const interval = setInterval(checkAndSync, 15000);
    return () => clearInterval(interval);
  }, [backendUrl, apiMode, adminApiKey, adminToken, isAuthenticated]);

  // Sync to Storage
  useEffect(() => {
    StorageService.saveTenants(tenants);
  }, [tenants]);

  useEffect(() => {
    StorageService.savePlans(plans);
  }, [plans]);

  useEffect(() => {
    StorageService.saveInvoices(invoices);
  }, [invoices]);

  useEffect(() => {
    StorageService.saveCoupons(coupons);
  }, [coupons]);

  useEffect(() => {
    StorageService.saveSystemHealth(systemHealth);
  }, [systemHealth]);

  useEffect(() => {
    StorageService.saveAnnouncements(announcements);
  }, [announcements]);

  useEffect(() => {
    StorageService.saveAuditLogs(auditLogs);
  }, [auditLogs]);

  // Log an Audit Entry
  const recordAudit = (
    action: string,
    targetType: AdminAuditLog['targetType'],
    targetId: string,
    targetName: string,
    details: Record<string, any>
  ) => {
    const newLog: AdminAuditLog = {
      id: `log_${Date.now()}`,
      timestamp: new Date().toISOString(),
      adminEmail: 'software.owner@apexpos.bh',
      adminName: 'Platform Owner',
      action,
      targetType,
      targetId,
      targetName,
      ipAddress: '192.168.1.1 (Local Session)',
      details,
    };
    setAuditLogs((prev) => [newLog, ...prev]);
  };

  // Recalculate dynamic SaaS metrics based on current tenant subscriptions
  const metrics = useMemo<SaaSMetrics>(() => {
    let mrr = 0;
    let activeCount = 0;
    let trialCount = 0;
    let totalVol = 0;
    let posCount = 0;

    tenants.forEach((t) => {
      totalVol += t.usage?.monthlyVolumeBHD || 0;
      posCount += t.usage?.currentPosRegisters || 0;

      if (t.status === 'TRIAL') {
        trialCount++;
      } else if (t.status === 'ACTIVE' || t.status === 'PAST_DUE') {
        activeCount++;
        const plan = plans.find((p) => p.id === t.planId);
        if (plan) {
          if (t.billingCycle === 'ANNUAL') {
            mrr += plan.priceAnnualBHD / 12;
          } else {
            mrr += plan.priceMonthlyBHD;
          }
        }
      }
    });

    const arr = mrr * 12;
    const arpu = activeCount > 0 ? mrr / activeCount : 0;
    const ltv = arpu * 24; // assumed 24-month avg retention

    return {
      mrrBHD: Math.round(mrr * 1000) / 1000,
      mrrGrowthPct: 18.4,
      arrBHD: Math.round(arr * 1000) / 1000,
      activeCustomers: activeCount,
      totalCustomers: tenants.length,
      trialCustomers: trialCount,
      churnRatePct: 1.2,
      arpuBHD: Math.round(arpu * 1000) / 1000,
      ltvBHD: Math.round(ltv * 1000) / 1000,
      totalPlatformVolumeBHD: Math.round(totalVol * 1000) / 1000,
      activePosTerminals: posCount,
    };
  }, [tenants, plans]);

  // Tenant Operations
  const addTenant = (tenantData: Omit<Tenant, 'id' | 'createdAt' | 'lastActiveAt' | 'usage'>) => {
    const id = `tenant_${Date.now()}`;
    const newTenant: Tenant = {
      ...tenantData,
      id,
      createdAt: new Date().toISOString(),
      lastActiveAt: new Date().toISOString(),
      usage: {
        currentUsers: 1,
        currentBranches: 1,
        currentPosRegisters: 1,
        monthlyTransactions: 0,
        monthlyVolumeBHD: 0,
        storageUsedMb: 120,
      },
    };

    setTenants((prev) => [newTenant, ...prev]);
    recordAudit('TENANT_PROVISIONED', 'TENANT', id, newTenant.name, {
      planName: newTenant.planName,
      cycle: newTenant.billingCycle,
    });
    showToast(`Provisioned new customer: ${newTenant.name}`, 'success');
  };

  const updateTenant = (tenantId: string, updates: Partial<Tenant>) => {
    setTenants((prev) =>
      prev.map((t) => {
        if (t.id === tenantId) {
          return { ...t, ...updates, updatedAt: new Date().toISOString() };
        }
        return t;
      })
    );
    showToast('Customer profile updated', 'success');
  };

  const changeTenantPlan = (tenantId: string, newPlanId: string, billingCycle: BillingCycle) => {
    const targetPlan = plans.find((p) => p.id === newPlanId);
    if (!targetPlan) return;

    setTenants((prev) =>
      prev.map((t) => {
        if (t.id === tenantId) {
          const updated: Tenant = {
            ...t,
            planId: targetPlan.id,
            planName: targetPlan.name,
            billingCycle,
            limits: targetPlan.limits,
            featureFlags: targetPlan.features,
            status: t.status === 'TRIAL' ? 'ACTIVE' : t.status,
            subscriptionRenewsAt: new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString(),
          };
          recordAudit('SUBSCRIPTION_PLAN_CHANGED', 'SUBSCRIPTION', t.id, t.name, {
            previousPlan: t.planName,
            newPlan: targetPlan.name,
            cycle: billingCycle,
          });
          return updated;
        }
        return t;
      })
    );
    showToast(`Plan updated to ${targetPlan.name} (${billingCycle})`, 'success');
  };

  const extendTenantTrial = (tenantId: string, additionalDays: number, note?: string) => {
    setTenants((prev) =>
      prev.map((t) => {
        if (t.id === tenantId) {
          const currentExpiry = t.trialExpiresAt ? new Date(t.trialExpiresAt) : new Date();
          const newDate = new Date(currentExpiry.getTime() + additionalDays * 24 * 60 * 60 * 1000);
          const updated: Tenant = {
            ...t,
            status: 'TRIAL',
            trialExpiresAt: newDate.toISOString(),
          };
          recordAudit('TRIAL_EXTENDED', 'TENANT', t.id, t.name, {
            additionalDays,
            newExpiry: newDate.toISOString(),
            note,
          });
          return updated;
        }
        return t;
      })
    );
    showToast(`Trial extended by +${additionalDays} days`, 'success');
  };

  const suspendTenant = (tenantId: string, reason: string) => {
    setTenants((prev) =>
      prev.map((t) => {
        if (t.id === tenantId) {
          const updated: Tenant = { ...t, status: 'SUSPENDED' };
          recordAudit('TENANT_SUSPENDED', 'TENANT', t.id, t.name, { reason });
          return updated;
        }
        return t;
      })
    );
    showToast('Customer account suspended', 'warning');
  };

  const reactivateTenant = (tenantId: string) => {
    setTenants((prev) =>
      prev.map((t) => {
        if (t.id === tenantId) {
          const updated: Tenant = { ...t, status: 'ACTIVE' };
          recordAudit('TENANT_REACTIVATED', 'TENANT', t.id, t.name, {});
          return updated;
        }
        return t;
      })
    );
    showToast('Customer account reactivated to Active status', 'success');
  };

  const toggleTenantFeature = (tenantId: string, featureKey: keyof Tenant['featureFlags'], value: boolean) => {
    setTenants((prev) =>
      prev.map((t) => {
        if (t.id === tenantId) {
          const updated: Tenant = {
            ...t,
            featureFlags: {
              ...t.featureFlags,
              [featureKey]: value,
            },
          };
          recordAudit('TENANT_FEATURE_TOGGLED', 'TENANT', t.id, t.name, { featureKey, value });
          return updated;
        }
        return t;
      })
    );
    showToast(`Feature flag ${String(featureKey)}: ${value ? 'Enabled' : 'Disabled'}`, 'info');
  };

  // Plan Operations
  const updatePlan = (planId: string, updates: Partial<SubscriptionPlan>) => {
    setPlans((prev) =>
      prev.map((p) => {
        if (p.id === planId) {
          const updated = { ...p, ...updates };
          recordAudit('PLAN_UPDATED', 'PLAN', p.id, p.name, updates);
          return updated;
        }
        return p;
      })
    );
    showToast('Subscription plan pricing/limits saved', 'success');
  };

  const addPlan = (newPlan: SubscriptionPlan) => {
    setPlans((prev) => [...prev, newPlan]);
    recordAudit('PLAN_CREATED', 'PLAN', newPlan.id, newPlan.name, { priceMonthly: newPlan.priceMonthlyBHD });
    showToast(`Created new plan: ${newPlan.name}`, 'success');
  };

  // Invoices
  const markInvoicePaid = (invoiceId: string, method: SaaSInvoice['paymentMethod'] = 'BENEFIT_PAY', reference?: string) => {
    setInvoices((prev) =>
      prev.map((inv) => {
        if (inv.id === invoiceId) {
          const updated: SaaSInvoice = {
            ...inv,
            status: 'PAID',
            paidAt: new Date().toISOString(),
            paymentMethod: method,
            paymentReference: reference || `REF-${Math.floor(100000 + Math.random() * 900000)}`,
          };
          recordAudit('SAAS_INVOICE_PAID', 'INVOICE', inv.id, inv.invoiceNumber, {
            amountBHD: inv.totalBHD,
            method,
            tenant: inv.tenantName,
          });
          return updated;
        }
        return inv;
      })
    );
    showToast(`Invoice marked as PAID`, 'success');
  };

  const createInvoice = (invoice: SaaSInvoice) => {
    setInvoices((prev) => [invoice, ...prev]);
    recordAudit('SAAS_INVOICE_GENERATED', 'INVOICE', invoice.id, invoice.invoiceNumber, {
      amountBHD: invoice.totalBHD,
      tenant: invoice.tenantName,
    });
    showToast(`Generated invoice ${invoice.invoiceNumber}`, 'success');
  };

  // Coupons
  const addCoupon = (coupon: Coupon) => {
    setCoupons((prev) => [coupon, ...prev]);
    recordAudit('COUPON_CREATED', 'SYSTEM', coupon.id, coupon.code, { discount: coupon.discountValue });
    showToast(`Coupon code ${coupon.code} active`, 'success');
  };

  const toggleCoupon = (couponId: string) => {
    setCoupons((prev) =>
      prev.map((c) => {
        if (c.id === couponId) {
          const updated = { ...c, isActive: !c.isActive };
          showToast(`Coupon ${c.code} is now ${updated.isActive ? 'Active' : 'Inactive'}`, 'info');
          return updated;
        }
        return c;
      })
    );
  };

  // Announcements & Health
  const addAnnouncement = (data: Omit<BroadcastAnnouncement, 'id' | 'createdAt'>) => {
    const newAnn: BroadcastAnnouncement = {
      ...data,
      id: `ann_${Date.now()}`,
      createdAt: new Date().toISOString(),
    };
    setAnnouncements((prev) => [newAnn, ...prev]);
    recordAudit('BROADCAST_PUBLISHED', 'SYSTEM', newAnn.id, newAnn.title, { level: newAnn.level });
    showToast('Broadcast banner published to all tenant apps', 'success');
  };

  const toggleAnnouncement = (id: string) => {
    setAnnouncements((prev) =>
      prev.map((a) => (a.id === id ? { ...a, isActive: !a.isActive } : a))
    );
  };

  const refreshHealthCheck = async () => {
    const res = await ApiService.testBackendHealth();
    setBackendStatus({
      online: res.online,
      message: res.message || '',
      latencyMs: res.latencyMs,
    });
    // refresh timestamps in list
    setSystemHealth((prev) =>
      prev.map((h) => ({
        ...h,
        lastChecked: new Date().toISOString(),
      }))
    );
    showToast('Platform telemetry refreshed', 'info');
  };

  const resetToDefaults = () => {
    StorageService.resetAllDefaults();
    setTenants(StorageService.getTenants());
    setPlans(StorageService.getPlans());
    setInvoices(StorageService.getInvoices());
    setCoupons(StorageService.getCoupons());
    setSystemHealth(StorageService.getSystemHealth());
    setAnnouncements(StorageService.getAnnouncements());
    setAuditLogs(StorageService.getAuditLogs());
    setRevenueTrends(StorageService.getRevenueTrends());
    showToast('All state reset to factory defaults', 'warning');
  };

  const purgeDemoData = async () => {
    const res = await ApiService.purgeBackendDemoData();
    StorageService.clearAllData();
    setTenants([]);
    setInvoices([]);
    showToast(
      res.message || 'Demo data purged successfully',
      res.success ? 'success' : 'info'
    );
    await refreshHealthCheck();
  };

  return (
    <AdminContext.Provider
      value={{
        activeTab,
        setActiveTab,
        tenants,
        plans,
        invoices,
        coupons,
        systemHealth,
        announcements,
        auditLogs,
        metrics,
        revenueTrends,
        apiMode,
        setApiMode,
        backendUrl,
        setBackendUrl,
        adminApiKey,
        setAdminApiKey,
        adminUser,
        adminToken,
        isAuthenticated,
        loginAdmin,
        logoutAdmin,
        setAdminMfaEnabled,
        releases,
        refreshReleases,
        publishRelease,
        setReleaseStatus,
        backendStatus,
        toasts,
        showToast,
        dismissToast,
        addTenant,
        updateTenant,
        changeTenantPlan,
        extendTenantTrial,
        suspendTenant,
        reactivateTenant,
        toggleTenantFeature,
        updatePlan,
        addPlan,
        markInvoicePaid,
        createInvoice,
        addCoupon,
        toggleCoupon,
        addAnnouncement,
        toggleAnnouncement,
        refreshHealthCheck,
        resetToDefaults,
        purgeDemoData,
      }}
    >
      {children}
    </AdminContext.Provider>
  );
};

export const useAdmin = (): AdminContextType => {
  const context = useContext(AdminContext);
  if (!context) {
    throw new Error('useAdmin must be used within an AdminProvider');
  }
  return context;
};
