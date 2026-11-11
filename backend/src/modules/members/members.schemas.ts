import { z } from 'zod';

export const inviteMemberSchema = z.object({
  email: z.string().email('Valid email is required'),
  roleId: z.string().uuid('Valid role ID is required'),
  validDays: z.number().int().min(1).max(365).optional(), // JIT temporary duration (e.g. 60 days for external accountant)
});

export type InviteMemberInput = z.infer<typeof inviteMemberSchema>;

export const acceptInviteSchema = z.object({
  token: z.string().min(1, 'Invitation token is required'),
  fullName: z.string().min(2, 'Full name must be at least 2 characters'),
  password: z.string().min(8, 'Password must be at least 8 characters'),
  phone: z.string().optional(),
});

export type AcceptInviteInput = z.infer<typeof acceptInviteSchema>;

export const updateMemberRolesSchema = z.object({
  roleIds: z.array(z.string().uuid()).min(1, 'At least one role must be assigned'),
  expiresAt: z.string().datetime().optional().nullable(), // Extend or modify JIT expiry
});

export type UpdateMemberRolesInput = z.infer<typeof updateMemberRolesSchema>;
