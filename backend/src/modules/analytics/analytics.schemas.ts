import { z } from 'zod';

export const ownerDashboardQuerySchema = z.object({
  timeframe: z.enum(['today', 'this_week', 'this_month', 'this_year', 'all_time']).default('this_month'),
  startDate: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, 'startDate must be in YYYY-MM-DD format')
    .optional(),
  endDate: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, 'endDate must be in YYYY-MM-DD format')
    .optional(),
});

export type OwnerDashboardQuery = z.infer<typeof ownerDashboardQuerySchema>;
