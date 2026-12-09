import { afterEach, describe, expect, it } from 'vitest';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { loadBackendEnv, resolvePrismaDatasourceUrl } from '../../src/core/config/env.js';

describe('Neon Environment & Prisma Datasource Configuration', () => {
  const originalEnv = { ...process.env };
  const tempDirs: string[] = [];

  afterEach(() => {
    process.env = { ...originalEnv };
    while (tempDirs.length > 0) {
      const dir = tempDirs.pop();
      if (dir) {
        rmSync(dir, { recursive: true, force: true });
      }
    }
  });

  describe('resolvePrismaDatasourceUrl', () => {
    it('returns undefined when DATABASE_URL is absent or blank', () => {
      expect(resolvePrismaDatasourceUrl(undefined)).toBeUndefined();
      expect(resolvePrismaDatasourceUrl('   ')).toBeUndefined();
    });

    it('appends pgbouncer=true, connect_timeout=30, and pool_timeout=30 for Neon -pooler hostnames', () => {
      const pooled =
        'postgresql://neondb_owner:pass@ep-cool-host-pooler.c-2.eu-west-2.aws.neon.tech/neondb?sslmode=require';
      const resolved = new URL(resolvePrismaDatasourceUrl(pooled)!);

      expect(resolved.hostname).toContain('-pooler');
      expect(resolved.searchParams.get('sslmode')).toBe('require');
      expect(resolved.searchParams.get('pgbouncer')).toBe('true');
      expect(resolved.searchParams.get('connect_timeout')).toBe('30');
      expect(resolved.searchParams.get('pool_timeout')).toBe('30');
    });

    it('preserves explicit pgbouncer and connect_timeout query parameters', () => {
      const pooled =
        'postgresql://neondb_owner:pass@ep-cool-host-pooler.c-2.eu-west-2.aws.neon.tech/neondb?pgbouncer=false&connect_timeout=30';
      const resolved = new URL(resolvePrismaDatasourceUrl(pooled)!);

      expect(resolved.searchParams.get('pgbouncer')).toBe('false');
      expect(resolved.searchParams.get('connect_timeout')).toBe('30');
    });

    it('leaves unpooled Neon and localhost URLs untouched', () => {
      const direct =
        'postgresql://neondb_owner:pass@ep-cool-host.c-2.eu-west-2.aws.neon.tech/neondb?sslmode=require';
      const local = 'postgresql://apex_admin:pass@localhost:5432/apex_db?schema=public';

      expect(resolvePrismaDatasourceUrl(direct)).toBe(direct);
      expect(resolvePrismaDatasourceUrl(local)).toBe(local);
    });
  });

  describe('loadBackendEnv', () => {
    it('prioritizes .env.local over .env while respecting existing process.env variables', () => {
      const dir = mkdtempSync(join(tmpdir(), 'apex-neon-env-'));
      tempDirs.push(dir);

      writeFileSync(
        join(dir, '.env'),
        'APEX_TEST_DB=from-dotenv\nAPEX_TEST_SHARED=from-dotenv-only\nAPEX_TEST_HOST_OVERRIDE=from-dotenv\n'
      );
      writeFileSync(
        join(dir, '.env.local'),
        'APEX_TEST_DB=from-dotenv-local\nAPEX_TEST_HOST_OVERRIDE=from-dotenv-local\n'
      );

      delete process.env.APEX_TEST_DB;
      delete process.env.APEX_TEST_SHARED;
      process.env.APEX_TEST_HOST_OVERRIDE = 'from-platform-env';

      loadBackendEnv({ baseDir: dir, force: true });

      expect(process.env.APEX_TEST_DB).toBe('from-dotenv-local');
      expect(process.env.APEX_TEST_SHARED).toBe('from-dotenv-only');
      expect(process.env.APEX_TEST_HOST_OVERRIDE).toBe('from-platform-env');
    });
  });
});
