import { z } from 'zod';

export const createReleaseSchema = z.object({
  platform: z.enum(['windows', 'macos', 'web']).default('windows'),
  version: z.string().regex(/^\d+\.\d+\.\d+$/, 'Version must follow SemVer (e.g. 1.0.1)'),
  minRequiredVersion: z
    .string()
    .regex(/^\d+\.\d+\.\d+$/, 'minRequiredVersion must follow SemVer')
    .optional(),
  severity: z.enum(['OPTIONAL', 'RECOMMENDED', 'CRITICAL']).default('OPTIONAL'),
  graceHours: z.number().int().min(0).max(720).default(72),
  lockAfterUtc: z.string().datetime().nullable().optional(),
  downloadUrl: z
    .string()
    .url('Download URL must be valid http/https URL')
    .refine((u) => u.startsWith('https://') || u.startsWith('http://'), {
      message: 'Download URL must use http:// or https://',
    }),
  sha256: z
    .string()
    .regex(/^[a-fA-F0-9]{64}$/, 'sha256 must be a valid 64-character hex digest'),
  signature: z.string().min(16).optional(),
  releaseNotes: z.string().max(4000).optional(),
});

export type CreateReleaseInput = z.infer<typeof createReleaseSchema>;
