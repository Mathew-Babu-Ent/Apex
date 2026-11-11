export type ReleaseSeverity = 'OPTIONAL' | 'RECOMMENDED' | 'CRITICAL';

export interface AppRelease {
  id: string;
  platform: 'windows' | 'macos' | 'web';
  version: string;
  minRequiredVersion: string;
  severity: ReleaseSeverity;
  graceHours: number;
  lockAfterUtc: string | null;
  downloadUrl: string;
  sha256: string;
  signature: string;
  releaseNotes?: string | null;
  isActive: boolean;
  publishedAt: string;
}

export interface PlatformAdminUser {
  id: string;
  email: string;
  fullName: string;
  isMfaEnabled: boolean;
}
