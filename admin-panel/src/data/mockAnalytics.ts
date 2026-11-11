import { SaaSMetrics, RevenueTrendPoint, PlanDistribution } from '../types/analytics';

export const initialMetrics: SaaSMetrics = {
  mrrBHD: 0,
  mrrGrowthPct: 0,
  arrBHD: 0,
  activeCustomers: 0,
  totalCustomers: 0,
  trialCustomers: 0,
  churnRatePct: 0,
  arpuBHD: 0,
  ltvBHD: 0,
  totalPlatformVolumeBHD: 0,
  activePosTerminals: 0,
};

export const initialRevenueTrends: RevenueTrendPoint[] = [];

export const initialPlanDistribution: PlanDistribution[] = [];
