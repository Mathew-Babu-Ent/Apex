import { z } from 'zod';

export const createRoleSchema = z.object({
  name: z.string().min(2, 'Role name must be at least 2 characters'),
  description: z.string().optional(),
  colorHex: z.number().int().transform((val) => (val > 0x00ffffff ? val & 0x00ffffff : val)).default(4937059), // Default grey/indigo
  priority: z.number().int().min(1).max(100).default(50), // Priority: 0 is reserved for Owner
  permissionKeys: z.array(z.string()).default([]),
});

export type CreateRoleInput = z.infer<typeof createRoleSchema>;

export const updateRoleSchema = z.object({
  name: z.string().min(2).optional(),
  description: z.string().optional(),
  colorHex: z.number().int().transform((val) => (val > 0x00ffffff ? val & 0x00ffffff : val)).optional(),
  priority: z.number().int().min(1).max(100).optional(),
  permissionKeys: z.array(z.string()).optional(),
});

export type UpdateRoleInput = z.infer<typeof updateRoleSchema>;
