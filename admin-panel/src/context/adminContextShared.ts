import { createContext, useContext } from 'react';
import { Tenant, BillingCycle } from '../types/tenant';
import { SubscriptionPlan } from '../types/subscription';
import { SaaSInvoice } from '../types/invoice';
import { Coupon } from '../types/coupon';
import { SystemHealthMetric, BroadcastAnnouncement, AdminAuditLog } from '../types/system';
import { SaaSMetrics, RevenueTrendPoint } from '../types/analytics';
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

export interface AdminContextType {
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

export const AdminContext = createContext<AdminContextType | undefined>(undefined);

export const useAdmin = (): AdminContextType => {
  const context = useContext(AdminContext);
  if (!context) {
    throw new Error('useAdmin must be used within an AdminProvider');
  }
  return context;
};
