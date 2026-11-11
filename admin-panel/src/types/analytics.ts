export interface SaaSMetrics {
  mrrBHD: number;
  mrrGrowthPct: number;
  arrBHD: number;
  activeCustomers: number;
  totalCustomers: number;
  trialCustomers: number;
  churnRatePct: number;
  arpuBHD: number; // Average Revenue Per User/Tenant
  ltvBHD: number; // Customer Lifetime Value
  totalPlatformVolumeBHD: number;
  activePosTerminals: number;
}

export interface RevenueTrendPoint {
  month: string;
  mrrBHD: number;
  netNewBHD: number;
  churnBHD: number;
  activeTenants: number;
}

export interface PlanDistribution {
  planName: string;
  count: number;
  revenueBHD: number;
  percentage: number;
  color: string;
}
