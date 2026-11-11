export interface SystemHealthMetric {
  serviceName: string;
  category: 'DATABASE' | 'QUEUE' | 'API' | 'STORAGE' | 'OUTBOX';
  status: 'HEALTHY' | 'DEGRADED' | 'DOWN';
  latencyMs: number;
  uptimePct: number;
  details: string;
  lastChecked: string;
}

export interface BroadcastAnnouncement {
  id: string;
  title: string;
  message: string;
  level: 'INFO' | 'WARNING' | 'CRITICAL';
  targetAudience: 'ALL' | 'ACTIVE' | 'TRIAL';
  activeFrom: string;
  activeUntil: string;
  dismissible: boolean;
  isActive: boolean;
  createdAt: string;
}

export interface AdminAuditLog {
  id: string;
  timestamp: string;
  adminEmail: string;
  adminName: string;
  action: string; // e.g. "SUBSCRIPTION_EXTENDED", "TENANT_SUSPENDED", "PLAN_PRICE_UPDATED"
  targetType: 'TENANT' | 'SUBSCRIPTION' | 'PLAN' | 'INVOICE' | 'SYSTEM';
  targetId: string;
  targetName: string;
  ipAddress: string;
  details: Record<string, any>;
}
