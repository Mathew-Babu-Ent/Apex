import { Tenant } from '../types/tenant';
import { SubscriptionPlan } from '../types/subscription';
import { SaaSInvoice } from '../types/invoice';
import { Coupon } from '../types/coupon';
import { SystemHealthMetric, BroadcastAnnouncement, AdminAuditLog } from '../types/system';
import { SaaSMetrics, RevenueTrendPoint, PlanDistribution } from '../types/analytics';

import { initialTenants } from '../data/mockTenants';
import { initialPlans } from '../data/mockPlans';
import { initialInvoices } from '../data/mockInvoices';
import { initialCoupons } from '../data/mockCoupons';
import { initialSystemHealth, initialAnnouncements, initialAuditLogs } from '../data/mockSystem';
import { initialMetrics, initialRevenueTrends, initialPlanDistribution } from '../data/mockAnalytics';

const STORAGE_KEYS = {
  TENANTS: 'apex_admin_tenants_v3_clean',
  PLANS: 'apex_admin_plans_v3_clean',
  INVOICES: 'apex_admin_invoices_v3_clean',
  COUPONS: 'apex_admin_coupons_v3_clean',
  HEALTH: 'apex_admin_health_v3_clean',
  ANNOUNCEMENTS: 'apex_admin_announcements_v3_clean',
  AUDIT_LOGS: 'apex_admin_audit_logs_v3_clean',
  METRICS: 'apex_admin_metrics_v3_clean',
  REVENUE_TRENDS: 'apex_admin_trends_v3_clean',
  API_MODE: 'apex_admin_api_mode_v3_clean',
  BACKEND_URL: 'apex_admin_backend_url_v3_clean',
};

const SESSION_KEYS = {
  ADMIN_JWT: 'apex_admin_jwt_session',
  ADMIN_USER: 'apex_admin_user_session',
  ADMIN_API_KEY: 'apex_admin_api_key_session',
};

const DEFAULT_BACKEND_URL =
  (typeof import.meta !== 'undefined' && import.meta.env?.VITE_API_BASE_URL) ||
  'http://localhost:3000';

/**
 * Restrict backend base URLs to explicit http/https origins (STRIDE: Tampering / SSRF-in-client).
 */
export function normalizeBackendUrl(rawUrl: string): string {
  try {
    const parsed = new URL(rawUrl.trim());
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
      return DEFAULT_BACKEND_URL;
    }
    return parsed.origin;
  } catch {
    return DEFAULT_BACKEND_URL;
  }
}

// Aggressively auto-purge any legacy mock demo data from previous sessions and versions
if (typeof window !== 'undefined') {
  try {
    const keysToRemove: string[] = [];
    for (let i = 0; i < localStorage.length; i++) {
      const k = localStorage.key(i);
      if (
        k &&
        (k.startsWith('apex_admin_tenants') ||
          k.startsWith('apex_admin_invoices') ||
          k.startsWith('apex_admin_metrics') ||
          k.startsWith('apex_admin_trends') ||
          k.startsWith('apex_admin_audit') ||
          k.startsWith('apex_admin_announcements') ||
          k.includes('clean_v2') ||
          k.includes('v1'))
      ) {
        keysToRemove.push(k);
      }
    }
    keysToRemove.forEach((k) => localStorage.removeItem(k));
  } catch {}
}

function loadItem<T>(key: string, defaultValue: T): T {
  try {
    const raw = localStorage.getItem(key);
    if (!raw) return defaultValue;
    return JSON.parse(raw);
  } catch {
    return defaultValue;
  }
}

function saveItem<T>(key: string, value: T): void {
  try {
    localStorage.setItem(key, JSON.stringify(value));
  } catch (err) {
    console.error(`Failed to save ${key} to localStorage`, err);
  }
}

export const StorageService = {
  getTenants: (): Tenant[] => {
    const tenants = loadItem<Tenant[]>(STORAGE_KEYS.TENANTS, []);
    // Defensive check: filter out any legacy demo mock companies
    const hasMock = tenants.some(
      (t) =>
        t.id?.startsWith('ten_00') ||
        t.name?.includes('Apex Retail') ||
        t.name?.includes('Kanoo') ||
        t.name?.includes('Pearl Bakery') ||
        t.name?.includes('Seef High') ||
        t.name?.includes('Al-Manama Supermarket')
    );
    if (hasMock) {
      saveItem(STORAGE_KEYS.TENANTS, []);
      return [];
    }
    return tenants;
  },
  saveTenants: (tenants: Tenant[]) => saveItem(STORAGE_KEYS.TENANTS, tenants),

  getPlans: (): SubscriptionPlan[] => loadItem(STORAGE_KEYS.PLANS, initialPlans),
  savePlans: (plans: SubscriptionPlan[]) => saveItem(STORAGE_KEYS.PLANS, plans),

  getInvoices: (): SaaSInvoice[] => loadItem(STORAGE_KEYS.INVOICES, initialInvoices),
  saveInvoices: (invoices: SaaSInvoice[]) => saveItem(STORAGE_KEYS.INVOICES, invoices),

  getCoupons: (): Coupon[] => loadItem(STORAGE_KEYS.COUPONS, initialCoupons),
  saveCoupons: (coupons: Coupon[]) => saveItem(STORAGE_KEYS.COUPONS, coupons),

  getSystemHealth: (): SystemHealthMetric[] => loadItem(STORAGE_KEYS.HEALTH, initialSystemHealth),
  saveSystemHealth: (health: SystemHealthMetric[]) => saveItem(STORAGE_KEYS.HEALTH, health),

  getAnnouncements: (): BroadcastAnnouncement[] => loadItem(STORAGE_KEYS.ANNOUNCEMENTS, initialAnnouncements),
  saveAnnouncements: (announcements: BroadcastAnnouncement[]) => saveItem(STORAGE_KEYS.ANNOUNCEMENTS, announcements),

  getAuditLogs: (): AdminAuditLog[] => loadItem(STORAGE_KEYS.AUDIT_LOGS, initialAuditLogs),
  saveAuditLogs: (logs: AdminAuditLog[]) => saveItem(STORAGE_KEYS.AUDIT_LOGS, logs),

  getMetrics: (): SaaSMetrics => loadItem(STORAGE_KEYS.METRICS, initialMetrics),
  saveMetrics: (metrics: SaaSMetrics) => saveItem(STORAGE_KEYS.METRICS, metrics),

  getRevenueTrends: (): RevenueTrendPoint[] => loadItem(STORAGE_KEYS.REVENUE_TRENDS, initialRevenueTrends),
  saveRevenueTrends: (trends: RevenueTrendPoint[]) => saveItem(STORAGE_KEYS.REVENUE_TRENDS, trends),

  getPlanDistribution: (): PlanDistribution[] => initialPlanDistribution,

  // Default to LIVE_BACKEND
  getApiMode: (): 'MOCK' | 'LIVE_BACKEND' => loadItem(STORAGE_KEYS.API_MODE, 'LIVE_BACKEND'),
  setApiMode: (mode: 'MOCK' | 'LIVE_BACKEND') => saveItem(STORAGE_KEYS.API_MODE, mode),

  getBackendUrl: (): string => normalizeBackendUrl(loadItem(STORAGE_KEYS.BACKEND_URL, DEFAULT_BACKEND_URL)),
  setBackendUrl: (url: string) => saveItem(STORAGE_KEYS.BACKEND_URL, normalizeBackendUrl(url)),

  // Keep Super-Admin JWT and API keys ephemeral in sessionStorage only — never persist in localStorage.
  getAdminToken: (): string => {
    try {
      return sessionStorage.getItem(SESSION_KEYS.ADMIN_JWT) || '';
    } catch {
      return '';
    }
  },
  setAdminToken: (token: string) => {
    try {
      const trimmed = token.trim();
      if (trimmed) {
        sessionStorage.setItem(SESSION_KEYS.ADMIN_JWT, trimmed);
      } else {
        sessionStorage.removeItem(SESSION_KEYS.ADMIN_JWT);
      }
    } catch {
      // Ignore storage errors in restricted contexts.
    }
  },
  getAdminUser: <T>(): T | null => {
    try {
      const raw = sessionStorage.getItem(SESSION_KEYS.ADMIN_USER);
      return raw ? (JSON.parse(raw) as T) : null;
    } catch {
      return null;
    }
  },
  setAdminUser: (user: unknown | null) => {
    try {
      if (user) {
        sessionStorage.setItem(SESSION_KEYS.ADMIN_USER, JSON.stringify(user));
      } else {
        sessionStorage.removeItem(SESSION_KEYS.ADMIN_USER);
      }
    } catch {
      // Ignore storage errors in restricted contexts.
    }
  },
  clearAdminSession: () => {
    try {
      sessionStorage.removeItem(SESSION_KEYS.ADMIN_JWT);
      sessionStorage.removeItem(SESSION_KEYS.ADMIN_USER);
      sessionStorage.removeItem(SESSION_KEYS.ADMIN_API_KEY);
    } catch {
      // Ignore storage errors in restricted contexts.
    }
  },
  getAdminApiKey: (): string => {
    try {
      return sessionStorage.getItem(SESSION_KEYS.ADMIN_API_KEY) || '';
    } catch {
      return '';
    }
  },
  setAdminApiKey: (key: string) => {
    try {
      const trimmed = key.trim();
      if (trimmed) {
        sessionStorage.setItem(SESSION_KEYS.ADMIN_API_KEY, trimmed);
      } else {
        sessionStorage.removeItem(SESSION_KEYS.ADMIN_API_KEY);
      }
    } catch {
      // Ignore storage failures in restricted contexts.
    }
  },

  clearAllData: () => {
    localStorage.setItem(STORAGE_KEYS.TENANTS, JSON.stringify([]));
    localStorage.setItem(STORAGE_KEYS.INVOICES, JSON.stringify([]));
    localStorage.removeItem(STORAGE_KEYS.METRICS);
    localStorage.removeItem(STORAGE_KEYS.REVENUE_TRENDS);
  },

  resetAllDefaults: () => {
    localStorage.removeItem(STORAGE_KEYS.TENANTS);
    localStorage.removeItem(STORAGE_KEYS.PLANS);
    localStorage.removeItem(STORAGE_KEYS.INVOICES);
    localStorage.removeItem(STORAGE_KEYS.COUPONS);
    localStorage.removeItem(STORAGE_KEYS.HEALTH);
    localStorage.removeItem(STORAGE_KEYS.ANNOUNCEMENTS);
    localStorage.removeItem(STORAGE_KEYS.AUDIT_LOGS);
    localStorage.removeItem(STORAGE_KEYS.METRICS);
    localStorage.removeItem(STORAGE_KEYS.REVENUE_TRENDS);
  },
};
