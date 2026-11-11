export interface Coupon {
  id: string;
  code: string;
  description: string;
  discountType: 'PERCENTAGE' | 'FIXED_BHD';
  discountValue: number; // e.g. 20 for 20% or 10.000 for BHD 10 off
  durationMonths: number; // e.g. 3 months or 12 months (0 = forever)
  maxRedemptions: number;
  timesRedeemed: number;
  validUntil: string;
  isActive: boolean;
  createdAt: string;
}
