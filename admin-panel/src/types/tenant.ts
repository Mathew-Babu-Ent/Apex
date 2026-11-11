export type SubscriptionStatus = 'ACTIVE' | 'TRIAL' | 'PAST_DUE' | 'SUSPENDED' | 'CANCELLED';

export type BillingCycle = 'MONTHLY' | 'ANNUAL';

export interface TenantLimits {
  maxUsers: number;
  maxBranches: number;
  maxPosRegisters: number;
  maxMonthlyTransactions: number;
  storageMb: number;
}

export interface TenantUsage {
  currentUsers: number;
  currentBranches: number;
  currentPosRegisters: number;
  monthlyTransactions: number;
  monthlyVolumeBHD: number;
  storageUsedMb: number;
}

export interface TenantFeatureFlags {
  posEngine: boolean;
  inventoryAvco: boolean;
  nbrTaxInvoicing: boolean;
  whatsappOutbox: boolean;
  financialReports: boolean;
  multiBranch: boolean;
  customRbac: boolean;
  apiAccess: boolean;
  aiFinancialInsights: boolean;
}

export interface Tenant {
  id: string;
  name: string;
  legalName: string;
  crNumber: string; // Bahrain Commercial Registration (e.g. "CR-98421-1")
  vatNumber: string; // Bahrain NBR VAT (e.g. "200049281900002")
  businessType: 'RETAIL' | 'RESTAURANT' | 'SERVICES' | 'SUPERMARKET' | 'PHARMACY' | 'TECH';
  contactPerson: string;
  email: string;
  phone: string;
  address: string;
  city: string;
  country: string;
  currency: string;
  status: SubscriptionStatus;
  planId: string;
  planName: string;
  billingCycle: BillingCycle;
  subscriptionStartedAt: string;
  subscriptionRenewsAt: string;
  trialExpiresAt?: string;
  autoRenew: boolean;
  limits: TenantLimits;
  usage: TenantUsage;
  featureFlags: TenantFeatureFlags;
  createdAt: string;
  lastActiveAt: string;
}
