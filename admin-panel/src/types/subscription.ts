import { BillingCycle, SubscriptionStatus, TenantLimits, TenantFeatureFlags } from './tenant';

export interface SubscriptionPlan {
  id: string;
  name: string;
  code: 'STARTER' | 'GROWTH' | 'ENTERPRISE' | 'CUSTOM';
  description: string;
  priceMonthlyBHD: number;
  priceAnnualBHD: number;
  discountAnnualPct: number; // e.g. 15% discount for annual
  isPopular?: boolean;
  isActive: boolean;
  limits: TenantLimits;
  features: TenantFeatureFlags;
  highlightFeatures: string[];
}

export interface CustomerSubscription {
  id: string;
  tenantId: string;
  tenantName: string;
  planId: string;
  planName: string;
  status: SubscriptionStatus;
  billingCycle: BillingCycle;
  amountBHD: number;
  currentPeriodStart: string;
  currentPeriodEnd: string;
  trialEndsAt?: string;
  cancelAtPeriodEnd: boolean;
  paymentMethod: 'BENEFIT_PAY' | 'CREDIT_CARD' | 'BANK_TRANSFER' | 'DIRECT_DEBIT';
  lastPaymentDate?: string;
  nextBillingDate: string;
  createdAt: string;
}
