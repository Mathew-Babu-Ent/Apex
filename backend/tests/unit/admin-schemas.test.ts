import { describe, it, expect } from 'vitest';
import {
  updateTenantStatusSchema,
  updateSubscriptionSchema,
  broadcastAnnouncementSchema,
} from '../../src/modules/admin/admin.schemas.js';

describe('SaaS Admin Schemas & Validation', () => {
  it('validates tenant status update inputs', () => {
    const valid = updateTenantStatusSchema.safeParse({
      status: 'SUSPENDED',
      reason: 'Delinquent subscription fee exceeding 30-day grace period',
    });
    expect(valid.success).toBe(true);

    const invalid = updateTenantStatusSchema.safeParse({
      status: 'NON_EXISTENT_STATUS',
    });
    expect(invalid.success).toBe(false);
  });

  it('validates subscription plan update payload', () => {
    const valid = updateSubscriptionSchema.safeParse({
      planId: 'plan_growth',
      planName: 'Apex Professional',
      billingCycle: 'ANNUAL',
      additionalTrialDays: 14,
    });
    expect(valid.success).toBe(true);

    const invalidCycle = updateSubscriptionSchema.safeParse({
      planId: 'plan_starter',
      planName: 'Apex Starter',
      billingCycle: 'WEEKLY',
    });
    expect(invalidCycle.success).toBe(false);
  });

  it('validates global announcement broadcast schema', () => {
    const valid = broadcastAnnouncementSchema.safeParse({
      title: 'Scheduled NBR 2.0 Maintenance',
      message: 'Rolling upgrade on Sunday at 02:00 AM AST',
      level: 'INFO',
      targetAudience: 'ALL',
    });
    expect(valid.success).toBe(true);

    const invalid = broadcastAnnouncementSchema.safeParse({
      title: 'Hi', // too short (<3)
      message: 'No', // too short (<5)
      level: 'CRITICAL',
    });
    expect(invalid.success).toBe(false);
  });
});
