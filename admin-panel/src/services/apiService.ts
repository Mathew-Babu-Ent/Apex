import { StorageService } from './storageService';
import { Tenant } from '../types/tenant';
import { SubscriptionPlan } from '../types/subscription';
import { SaaSInvoice } from '../types/invoice';
import { SaaSMetrics } from '../types/analytics';
import { AppRelease, PlatformAdminUser, ReleaseSeverity } from '../types/release';

export interface OnboardingRequestRecord {
  id: string;
  referenceCode: string;
  companyName: string;
  crNumber?: string | null;
  vatNumber?: string | null;
  contactName: string;
  email: string;
  phone: string;
  planId: 'plan_starter' | 'plan_growth' | 'plan_enterprise';
  billingCycle: 'MONTHLY' | 'ANNUAL';
  notes?: string | null;
  status: 'PENDING' | 'APPROVED' | 'REJECTED';
  provisionedCompanyId?: string | null;
  createdAt: string;
}

function buildAdminHeaders(extra: Record<string, string> = {}): Record<string, string> {
  const token = StorageService.getAdminToken() || StorageService.getAdminApiKey();
  return {
    ...extra,
    ...(token ? { Authorization: `Bearer ${token}` } : {}),
  };
}

export const ApiService = {
  async loginAdmin(
    email: string,
    password: string,
    totpCode?: string
  ): Promise<{ success: boolean; token?: string; admin?: PlatformAdminUser; error?: string }> {
    const backendUrl = StorageService.getBackendUrl();
    try {
      const res = await fetch(`${backendUrl}/api/v1/admin/auth/login`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          email: email.trim(),
          password,
          ...(totpCode?.trim() ? { totpCode: totpCode.trim() } : {}),
        }),
        signal: AbortSignal.timeout(6000),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) {
        return { success: false, error: data.message || `Authentication failed (${res.status})` };
      }
      return { success: true, token: data.token, admin: data.admin };
    } catch (err: any) {
      return { success: false, error: err?.message || 'Unable to reach Fastify backend' };
    }
  },

  async setupAdminMfa(
    currentTotpCode?: string
  ): Promise<{ success: boolean; secret?: string; qrCodeUrl?: string; error?: string }> {
    const backendUrl = StorageService.getBackendUrl();
    try {
      const res = await fetch(`${backendUrl}/api/v1/admin/auth/mfa/setup`, {
        method: 'POST',
        headers: buildAdminHeaders({ 'Content-Type': 'application/json' }),
        body: JSON.stringify(currentTotpCode ? { currentTotpCode } : {}),
        signal: AbortSignal.timeout(5000),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) {
        return { success: false, error: data.message || `Error ${res.status}` };
      }
      return { success: true, secret: data.secret, qrCodeUrl: data.qrCodeUrl };
    } catch (err: any) {
      return { success: false, error: err?.message || 'Network error' };
    }
  },

  async verifyAdminMfa(token: string): Promise<{ success: boolean; message?: string; error?: string }> {
    const backendUrl = StorageService.getBackendUrl();
    try {
      const res = await fetch(`${backendUrl}/api/v1/admin/auth/mfa/verify`, {
        method: 'POST',
        headers: buildAdminHeaders({ 'Content-Type': 'application/json' }),
        body: JSON.stringify({ token }),
        signal: AbortSignal.timeout(5000),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) {
        return { success: false, error: data.message || `Verification failed (${res.status})` };
      }
      return { success: true, message: data.message };
    } catch (err: any) {
      return { success: false, error: err?.message || 'Network error' };
    }
  },

  async fetchTenants(): Promise<Tenant[]> {
    const backendUrl = StorageService.getBackendUrl();
    const mode = StorageService.getApiMode();

    if (mode === 'LIVE_BACKEND') {
      try {
        const res = await fetch(`${backendUrl}/api/v1/admin/tenants`, {
          headers: buildAdminHeaders(),
          signal: AbortSignal.timeout(4000),
        });
        if (res.ok) {
          const data = await res.json();
          if (data && Array.isArray(data.tenants)) {
            return data.tenants;
          }
        }
      } catch (err) {
        console.warn('Backend not responding, falling back to local cache', err);
      }
    }
    return StorageService.getTenants();
  },

  async fetchOverviewMetrics(): Promise<SaaSMetrics | null> {
    const backendUrl = StorageService.getBackendUrl();
    const mode = StorageService.getApiMode();

    if (mode === 'LIVE_BACKEND') {
      try {
        const res = await fetch(`${backendUrl}/api/v1/admin/overview`, {
          headers: buildAdminHeaders(),
          signal: AbortSignal.timeout(4000),
        });
        if (res.ok) {
          const data = await res.json();
          if (data && data.overview) {
            const ov = data.overview;
            return {
              mrrBHD: ov.estimatedMrrBHD || 0,
              mrrGrowthPct: 0,
              arrBHD: ov.estimatedArrBHD || 0,
              activeCustomers: ov.activeSubscriptions || 0,
              totalCustomers: ov.totalTenants || 0,
              trialCustomers: ov.trialTenants || 0,
              churnRatePct: 0,
              arpuBHD: ov.activeSubscriptions > 0 ? (ov.estimatedMrrBHD || 0) / ov.activeSubscriptions : 0,
              ltvBHD: ((ov.estimatedMrrBHD || 0) / (ov.activeSubscriptions || 1)) * 24,
              totalPlatformVolumeBHD: ov.platformGrossVolumeBHD || 0,
              activePosTerminals: ov.totalTenants || 0,
            };
          }
        }
      } catch (err) {
        console.warn('Backend metrics not responding, using local calculation', err);
      }
    }
    return null;
  },

  async updateTenantStatus(tenantId: string, status: string, reason?: string): Promise<boolean> {
    const backendUrl = StorageService.getBackendUrl();
    const mode = StorageService.getApiMode();

    if (mode === 'LIVE_BACKEND') {
      try {
        const res = await fetch(`${backendUrl}/api/v1/admin/tenants/${encodeURIComponent(tenantId)}/status`, {
          method: 'PATCH',
          headers: buildAdminHeaders({ 'Content-Type': 'application/json' }),
          body: JSON.stringify({ status, reason }),
          signal: AbortSignal.timeout(4000),
        });
        return res.ok;
      } catch (err) {
        console.error('Failed to update tenant status on backend', err);
      }
    }
    return true;
  },

  async fetchReleases(): Promise<AppRelease[]> {
    const backendUrl = StorageService.getBackendUrl();
    if (StorageService.getApiMode() !== 'LIVE_BACKEND') return [];
    try {
      const res = await fetch(`${backendUrl}/api/v1/admin/releases`, {
        headers: buildAdminHeaders(),
        signal: AbortSignal.timeout(4000),
      });
      if (res.ok) {
        const data = await res.json();
        return Array.isArray(data.releases) ? data.releases : [];
      }
    } catch (err) {
      console.warn('Failed to fetch releases', err);
    }
    return [];
  },

  async publishRelease(payload: {
    platform: 'windows' | 'macos' | 'web';
    version: string;
    minRequiredVersion?: string;
    severity: ReleaseSeverity;
    graceHours: number;
    downloadUrl: string;
    sha256: string;
    signature?: string;
    releaseNotes?: string;
  }): Promise<{ success: boolean; release?: AppRelease; error?: string }> {
    const backendUrl = StorageService.getBackendUrl();
    try {
      const res = await fetch(`${backendUrl}/api/v1/admin/releases`, {
        method: 'POST',
        headers: buildAdminHeaders({ 'Content-Type': 'application/json' }),
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(6000),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) {
        return { success: false, error: data.message || `Release failed (${res.status})` };
      }
      return { success: true, release: data.release };
    } catch (err: any) {
      return { success: false, error: err?.message || 'Connection refused' };
    }
  },

  async setReleaseStatus(releaseId: string, isActive: boolean): Promise<boolean> {
    const backendUrl = StorageService.getBackendUrl();
    try {
      const res = await fetch(`${backendUrl}/api/v1/admin/releases/${encodeURIComponent(releaseId)}/status`, {
        method: 'PATCH',
        headers: buildAdminHeaders({ 'Content-Type': 'application/json' }),
        body: JSON.stringify({ isActive }),
        signal: AbortSignal.timeout(4000),
      });
      return res.ok;
    } catch {
      return false;
    }
  },

  async purgeBackendDemoData(): Promise<{ success: boolean; message: string }> {
    const backendUrl = StorageService.getBackendUrl();
    try {
      const res = await fetch(`${backendUrl}/api/v1/admin/system/purge-demo-data`, {
        method: 'POST',
        headers: buildAdminHeaders(),
        signal: AbortSignal.timeout(6000),
      });
      if (res.ok) {
        const data = await res.json();
        return {
          success: true,
          message: `Deleted ${data.result?.deletedCompaniesCount || 0} demo companies and ${data.result?.deletedUsersCount || 0} demo users from PostgreSQL.`,
        };
      }
      return { success: false, message: `Server error: ${res.status}` };
    } catch (err: any) {
      return { success: false, message: err.message || 'Connection refused' };
    }
  },

  async fetchPlans(): Promise<SubscriptionPlan[]> {
    return StorageService.getPlans();
  },

  async fetchInvoices(): Promise<SaaSInvoice[]> {
    return StorageService.getInvoices();
  },

  async fetchOnboardingRequests(): Promise<OnboardingRequestRecord[]> {
    const backendUrl = StorageService.getBackendUrl();
    try {
      const res = await fetch(`${backendUrl}/api/v1/admin/onboarding-requests`, {
        headers: buildAdminHeaders(),
        signal: AbortSignal.timeout(5000),
      });
      if (!res.ok) return [];
      const data = await res.json();
      return data.requests || [];
    } catch {
      return [];
    }
  },

  async updateOnboardingRequestStatus(
    id: string,
    status: 'PENDING' | 'REJECTED'
  ): Promise<boolean> {
    const backendUrl = StorageService.getBackendUrl();
    try {
      const res = await fetch(`${backendUrl}/api/v1/admin/onboarding-requests/${encodeURIComponent(id)}`, {
        method: 'PATCH',
        headers: buildAdminHeaders({ 'Content-Type': 'application/json' }),
        body: JSON.stringify({ status }),
        signal: AbortSignal.timeout(5000),
      });
      return res.ok;
    } catch {
      return false;
    }
  },

  async provisionTenant(payload: {
    companyName: string;
    legalName?: string;
    crNumber?: string;
    vatNumber?: string;
    address?: string;
    ownerEmail: string;
    planId: 'plan_starter' | 'plan_growth' | 'plan_enterprise';
    billingCycle: 'MONTHLY' | 'ANNUAL';
    status: 'ACTIVE' | 'TRIAL';
    onboardingRequestId?: string;
  }): Promise<{
    success: boolean;
    company?: { id: string; name: string; status: string; planId: string; billingCycle: string };
    invitation?: { id: string; email: string; token: string; inviteLink: string; expiresAt: string };
    error?: string;
  }> {
    const backendUrl = StorageService.getBackendUrl();
    try {
      const res = await fetch(`${backendUrl}/api/v1/admin/tenants`, {
        method: 'POST',
        headers: buildAdminHeaders({ 'Content-Type': 'application/json' }),
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(8000),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) {
        return { success: false, error: data.message || `Provisioning failed (${res.status})` };
      }
      return { success: true, company: data.company, invitation: data.invitation };
    } catch (err: any) {
      return { success: false, error: err?.message || 'Unable to reach backend' };
    }
  },

  async testBackendHealth(): Promise<{ online: boolean; latencyMs?: number; message?: string }> {
    const backendUrl = StorageService.getBackendUrl();
    const start = Date.now();
    try {
      const res = await fetch(`${backendUrl}/health`, { signal: AbortSignal.timeout(3000) });
      const latency = Date.now() - start;
      if (res.ok) {
        const data = await res.json();
        return { online: true, latencyMs: latency, message: `Connected (Fastify ${data.status})` };
      }
      return { online: false, message: `Status code ${res.status}` };
    } catch (err: any) {
      return { online: false, message: err.message || 'Connection refused' };
    }
  },
};
