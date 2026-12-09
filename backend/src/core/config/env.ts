import { existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { config as dotenvConfig } from 'dotenv';

let envLoaded = false;

/**
 * Resolves the backend root directory whether running from `src/` via tsx/vitest
 * or compiled `dist/` under Node.js.
 */
function resolveBackendRoot(): string {
  const fromModule = resolve(__dirname, '..', '..', '..');
  if (existsSync(resolve(fromModule, 'package.json'))) {
    return fromModule;
  }
  return process.cwd();
}

/**
 * Loads `.env.local` first (giving Neon branch pulls local precedence) followed
 * by `.env` for shared settings, while never overriding explicit host/CI env vars.
 */
export function loadBackendEnv(options?: { baseDir?: string; force?: boolean }): void {
  if (envLoaded && !options?.force) {
    return;
  }

  const rootDir = options?.baseDir ?? resolveBackendRoot();
  const envFiles = ['.env.local', '.env'];

  for (const fileName of envFiles) {
    const filePath = resolve(rootDir, fileName);
    if (existsSync(filePath)) {
      dotenvConfig({ path: filePath, override: false });
    }
  }

  if (!options?.baseDir) {
    envLoaded = true;
  }
}

/**
 * Normalizes Neon pooled Postgres URLs (`-pooler` hostname) so Prisma Client
 * works safely through PgBouncer transaction pooling without prepared-statement collisions.
 */
export function resolvePrismaDatasourceUrl(rawUrl?: string): string | undefined {
  const trimmed = rawUrl?.trim();
  if (!trimmed) {
    return undefined;
  }

  try {
    const parsed = new URL(trimmed);
    const isPostgres = parsed.protocol === 'postgresql:' || parsed.protocol === 'postgres:';
    if (isPostgres && parsed.hostname.includes('-pooler')) {
      // PgBouncer transaction pooling drops session prepared statements (`s0` already exists).
      if (!parsed.searchParams.has('pgbouncer')) {
        parsed.searchParams.set('pgbouncer', 'true');
      }
      // Give Neon scale-to-zero cold starts sufficient connect and pool headroom unless explicitly set.
      if (!parsed.searchParams.has('connect_timeout')) {
        parsed.searchParams.set('connect_timeout', '30');
      }
      if (!parsed.searchParams.has('pool_timeout')) {
        parsed.searchParams.set('pool_timeout', '30');
      }
    }
    return parsed.toString();
  } catch {
    return trimmed;
  }
}
