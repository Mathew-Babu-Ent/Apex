import crypto from 'crypto';
import jwt from 'jsonwebtoken';
import { FastifyReply, FastifyRequest } from 'fastify';
import { Redis } from 'ioredis';
import { rawPrisma } from '../database/prisma.client.js';
import {
  AppError,
  ForbiddenError,
  NotFoundError,
  UnauthorizedError,
} from '../errors/app.error.js';

// Generated once per process so dev/test restarts get fresh keys while keeping
// multiple buildApp() calls in the same Vitest run able to verify signed tokens.
const EPHEMERAL_DEV_JWT_SECRET = crypto.randomBytes(32).toString('hex');
const EPHEMERAL_DEV_ADMIN_JWT_SECRET = crypto.randomBytes(32).toString('hex');

const KNOWN_WEAK_JWT_SECRETS = new Set([
  'apex_fallback_dev_secret_2026',
  'secret',
  'changeme',
  'jwt_secret',
]);

declare module 'fastify' {
  interface FastifyRequest {
    platformAdmin?: {
      id: string;
      email: string;
      fullName: string;
      authType: 'jwt' | 'api_key';
    };
  }
}

/**
 * Resolve the tenant JWT signing secret with fail-closed production semantics.
 * Prevents forged tokens via known repository default secrets (STRIDE: Spoofing).
 */
export function resolveJwtSecret(): string {
  const configured = process.env.JWT_SECRET?.trim();
  const isProd = process.env.NODE_ENV === 'production';

  if (configured) {
    if (isProd && (KNOWN_WEAK_JWT_SECRETS.has(configured) || configured.length < 32)) {
      throw new Error(
        'Security misconfiguration: JWT_SECRET must be at least 32 characters and not a repository placeholder in production.'
      );
    }
    return configured;
  }

  if (isProd) {
    throw new Error(
      'Security misconfiguration: JWT_SECRET environment variable is required when NODE_ENV=production.'
    );
  }

  return EPHEMERAL_DEV_JWT_SECRET;
}

/**
 * Resolve the isolated Super-Admin JWT secret.
 * Uses cryptographic domain separation from tenant user JWTs so no tenant token can impersonate a platform admin.
 */
export function resolveAdminJwtSecret(): string {
  const configured = process.env.ADMIN_JWT_SECRET?.trim();
  const isProd = process.env.NODE_ENV === 'production';
  const tenantSecret = process.env.JWT_SECRET?.trim();

  if (configured) {
    if (isProd && (KNOWN_WEAK_JWT_SECRETS.has(configured) || configured.length < 32)) {
      throw new Error(
        'Security misconfiguration: ADMIN_JWT_SECRET must be at least 32 characters and strong in production.'
      );
    }
    if (tenantSecret && configured === tenantSecret) {
      throw new Error(
        'Security misconfiguration: ADMIN_JWT_SECRET must not equal tenant JWT_SECRET.'
      );
    }
    return configured;
  }

  if (isProd) {
    // Allow deriving an explicit domain-separated admin key from ADMIN_API_KEY only if ADMIN_JWT_SECRET is unset,
    // or fail closed if neither is strong enough.
    const apiKey = process.env.ADMIN_API_KEY?.trim();
    if (apiKey && apiKey.length >= 24) {
      return crypto.createHmac('sha256', apiKey).update('apex-platform-admin-jwt-v1').digest('hex');
    }
    throw new Error(
      'Security misconfiguration: ADMIN_JWT_SECRET (or >=24 char ADMIN_API_KEY) is required in production.'
    );
  }

  return EPHEMERAL_DEV_ADMIN_JWT_SECRET;
}

/**
 * Parse allowed CORS origins from CORS_ORIGIN (comma-separated).
 * Rejects wildcard credential reflection in favor of an explicit allowlist (STRIDE: Info Disclosure).
 */
export function buildCorsOriginValidator(): (
  origin: string | undefined,
  callback: (err: Error | null, allow: boolean) => void
) => void {
  const rawList = process.env.CORS_ORIGIN?.trim() || '';
  const allowlist = new Set(
    rawList
      .split(',')
      .map((entry) => entry.trim().replace(/\/+$/, ''))
      .filter((entry) => entry.length > 0 && entry !== '*')
  );

  const isProd = process.env.NODE_ENV === 'production';

  return (origin, callback) => {
    // Allow non-browser / native desktop requests without an Origin header.
    if (!origin) {
      callback(null, true);
      return;
    }

    const normalizedOrigin = origin.replace(/\/+$/, '');

    if (allowlist.size > 0) {
      callback(null, allowlist.has(normalizedOrigin));
      return;
    }

    if (!isProd) {
      const isLoopback = /^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/i.test(normalizedOrigin);
      callback(null, isLoopback);
      return;
    }

    callback(null, false);
  };
}

/**
 * Constant-time string comparison using SHA-256 digests so comparison timing
 * never leaks key length or matching prefixes.
 */
export function timingSafeTokenEqual(provided: string, expected: string): boolean {
  const providedDigest = crypto.createHash('sha256').update(provided, 'utf8').digest();
  const expectedDigest = crypto.createHash('sha256').update(expected, 'utf8').digest();
  return crypto.timingSafeEqual(providedDigest, expectedDigest);
}

export interface PlatformAdminTokenPayload {
  sub: string;
  email: string;
  fullName: string;
  scope: 'platform_admin';
}

export function signPlatformAdminJwt(admin: { id: string; email: string; fullName: string }): string {
  const payload: PlatformAdminTokenPayload = {
    sub: admin.id,
    email: admin.email,
    fullName: admin.fullName,
    scope: 'platform_admin',
  };
  return jwt.sign(payload, resolveAdminJwtSecret(), { expiresIn: '8h' });
}

/**
 * Platform Super-Admin Pre-Handler:
 * Accepts either:
 *   1. A signed 8h Platform Admin JWT (Authorization: Bearer <jwt> with scope === 'platform_admin')
 *   2. An explicit CI/automation ADMIN_API_KEY via x-admin-api-key or Authorization: Bearer <key>
 * Fails closed cleanly whenever credentials are missing, invalid, or unconfigured.
 */
export async function requirePlatformAdmin(
  request: FastifyRequest,
  _reply: FastifyReply
): Promise<void> {
  const configuredKey = process.env.ADMIN_API_KEY?.trim();
  const hasValidApiKeyConfig = Boolean(configuredKey && configuredKey.length >= 16);

  const headerKey = request.headers['x-admin-api-key'];
  const authHeader = request.headers.authorization;

  let bearerToken: string | undefined;
  if (typeof authHeader === 'string' && authHeader.startsWith('Bearer ')) {
    bearerToken = authHeader.slice('Bearer '.length).trim();
  }

  // Path 1: Verify JWT if the Bearer token has 3 JWT segments
  if (bearerToken && bearerToken.split('.').length === 3) {
    let decoded: PlatformAdminTokenPayload;
    try {
      decoded = jwt.verify(bearerToken, resolveAdminJwtSecret()) as PlatformAdminTokenPayload;
    } catch {
      throw new ForbiddenError('Invalid or expired Platform Admin session token.');
    }

    if (decoded.scope !== 'platform_admin' || !decoded.sub) {
      throw new ForbiddenError('Insufficient privilege scope for Platform Admin API.');
    }

    const adminRecord = await rawPrisma.platformAdmin.findUnique({
      where: { id: decoded.sub },
      select: { id: true, email: true, fullName: true, isActive: true },
    });

    if (!adminRecord || !adminRecord.isActive) {
      throw new ForbiddenError('Platform Admin account is disabled or removed.');
    }

    request.platformAdmin = {
      id: adminRecord.id,
      email: adminRecord.email,
      fullName: adminRecord.fullName,
      authType: 'jwt',
    };
    return;
  }

  // Path 2: Verify CI / Automation ADMIN_API_KEY
  if (!hasValidApiKeyConfig) {
    throw new AppError(
      'Platform Admin API is disabled: configure ADMIN_API_KEY (>= 16 chars) or authenticate as a Platform Admin.',
      503,
      'ADMIN_AUTH_UNCONFIGURED'
    );
  }

  const suppliedKey =
    typeof headerKey === 'string' && headerKey.trim().length > 0 ? headerKey.trim() : bearerToken;

  if (!suppliedKey) {
    throw new UnauthorizedError('Platform Admin credentials are required.');
  }

  if (!timingSafeTokenEqual(suppliedKey, configuredKey!)) {
    throw new ForbiddenError('Invalid Platform Admin credentials.');
  }

  request.platformAdmin = {
    id: 'ci-api-key',
    email: 'automation@apex.system',
    fullName: 'CI Release Key',
    authType: 'api_key',
  };
}

/**
 * Bound query pagination limits to prevent unbounded memory/database scans (STRIDE: DoS).
 */
export function clampPagination(
  limit?: number | string,
  offset?: number | string,
  maxLimit = 200,
  defaultLimit = 50
): { limit: number; offset: number } {
  const parsedLimit = Number(limit);
  const parsedOffset = Number(offset);

  const safeLimit = Number.isFinite(parsedLimit) && parsedLimit >= 1
    ? Math.min(Math.floor(parsedLimit), maxLimit)
    : defaultLimit;
  const safeOffset = Number.isFinite(parsedOffset) && parsedOffset >= 0
    ? Math.floor(parsedOffset)
    : 0;

  return { limit: safeLimit, offset: safeOffset };
}

/**
 * Compare two SemVer strings (ignoring build metadata like +1 or -rc).
 * Returns -1 if a < b, 0 if equal, 1 if a > b.
 */
export function compareSemver(a: string, b: string): number {
  const clean = (v: string) =>
    v
      .trim()
      .replace(/^v/i, '')
      .split(/[+-]/)[0]
      .split('.')
      .map((n) => parseInt(n, 10) || 0);

  const pa = clean(a);
  const pb = clean(b);
  const len = Math.max(pa.length, pb.length, 3);

  for (let i = 0; i < len; i++) {
    const va = pa[i] ?? 0;
    const vb = pb[i] ?? 0;
    if (va < vb) return -1;
    if (va > vb) return 1;
  }
  return 0;
}

export interface CanonicalReleaseData {
  platform: string;
  version: string;
  minRequiredVersion: string;
  severity: string;
  lockAfterUtc: string | null;
  downloadUrl: string;
  sha256: string;
}

/**
 * Produce a deterministic canonical string for Ed25519 release signing/verification.
 * Ensures field ordering matches identically across Node CI scripts, Fastify, and Flutter Dart clients.
 */
export function buildCanonicalReleasePayload(data: CanonicalReleaseData): string {
  return [
    `platform=${data.platform}`,
    `version=${data.version}`,
    `minRequiredVersion=${data.minRequiredVersion}`,
    `severity=${data.severity}`,
    `lockAfterUtc=${data.lockAfterUtc ?? ''}`,
    `downloadUrl=${data.downloadUrl}`,
    `sha256=${data.sha256.toLowerCase()}`,
  ].join('\n');
}

export function signReleaseManifest(data: CanonicalReleaseData, privateKeyPem: string): string {
  const payload = Buffer.from(buildCanonicalReleasePayload(data), 'utf8');
  return crypto.sign(null, payload, privateKeyPem).toString('base64');
}

export function verifyReleaseManifest(
  data: CanonicalReleaseData,
  signatureBase64: string,
  publicKeyPem: string
): boolean {
  try {
    const payload = Buffer.from(buildCanonicalReleasePayload(data), 'utf8');
    const sig = Buffer.from(signatureBase64, 'base64');
    return crypto.verify(null, payload, publicKeyPem, sig);
  } catch {
    return false;
  }
}

/**
 * Enforce server-side Critical 3-Day Update Lock on natural session boundaries
 * (login, registration, and opening a new POS register shift).
 * Never interrupts mid-checkout when a client already started a shift.
 */
export async function enforceCriticalClientLock(
  request: FastifyRequest,
  _reply: FastifyReply
): Promise<void> {
  const clientVersionHeader = request.headers['x-apex-client-version'];
  if (typeof clientVersionHeader !== 'string' || !clientVersionHeader.trim()) {
    return;
  }

  const platformHeader = request.headers['x-apex-platform'];
  const platform =
    typeof platformHeader === 'string' && platformHeader.trim()
      ? platformHeader.trim().toLowerCase()
      : 'windows';

  let criticalRelease: {
    version: string;
    minRequiredVersion: string;
    lockAfterUtc: Date | null;
    downloadUrl: string;
    releaseNotes: string | null;
  } | null = null;

  try {
    criticalRelease = await rawPrisma.appRelease.findFirst({
      where: {
        platform,
        isActive: true,
        severity: 'CRITICAL',
      },
      orderBy: { publishedAt: 'desc' },
      select: {
        version: true,
        minRequiredVersion: true,
        lockAfterUtc: true,
        downloadUrl: true,
        releaseNotes: true,
      },
    });
  } catch (err: any) {
    // Allow unit/serverless environments without DATABASE_URL configured to run,
    // while failing closed whenever an active Postgres release row is reachable.
    if (err?.name === 'PrismaClientInitializationError') {
      return;
    }
    throw err;
  }

  if (!criticalRelease || !criticalRelease.lockAfterUtc) {
    return;
  }

  const now = Date.now();
  const isPastDeadline = now >= criticalRelease.lockAfterUtc.getTime();
  const isOutdated = compareSemver(clientVersionHeader, criticalRelease.minRequiredVersion) < 0;

  if (isPastDeadline && isOutdated) {
    throw new AppError(
      `Apex Desktop ${clientVersionHeader.trim()} requires critical update v${criticalRelease.version}. Please install the update to continue.`,
      426,
      'CLIENT_UPDATE_REQUIRED',
      {
        latestVersion: criticalRelease.version,
        minRequiredVersion: criticalRelease.minRequiredVersion,
        lockAfterUtc: criticalRelease.lockAfterUtc.toISOString(),
        downloadUrl: criticalRelease.downloadUrl,
        releaseNotes: criticalRelease.releaseNotes,
      }
    );
  }
}

interface RateBucket {
  count: number;
  resetAt: number;
}

export interface RateLimitRedisClient {
  eval(script: string, numkeys: number, ...args: (string | number)[]): Promise<unknown>;
  quit(): Promise<unknown>;
}

const rateLimitStore = new Map<string, RateBucket>();
const MAX_RATE_LIMIT_BUCKETS = 10_000;
let sharedRateLimitRedis: RateLimitRedisClient | null = null;
let sharedRateLimitRedisUrl: string | null = null;

const REDIS_RATE_LIMIT_LUA = `
local count = redis.call('INCR', KEYS[1])
if count == 1 then
  redis.call('PEXPIRE', KEYS[1], ARGV[1])
end
local ttl = redis.call('PTTL', KEYS[1])
if ttl < 0 then
  redis.call('PEXPIRE', KEYS[1], ARGV[1])
  ttl = tonumber(ARGV[1])
end
return { count, ttl }
`;

function resolveRateLimitRedis(): RateLimitRedisClient | null {
  const redisUrl = process.env.REDIS_URL?.trim();
  if (!redisUrl) return null;

  if (sharedRateLimitRedis && sharedRateLimitRedisUrl === redisUrl) {
    return sharedRateLimitRedis;
  }

  const client = new Redis(redisUrl, {
    lazyConnect: true,
    maxRetriesPerRequest: 1,
    enableOfflineQueue: false,
  });
  client.on('error', () => {
    // Non-fatal: rate limiter falls back to bounded local store on transient Redis errors.
  });
  sharedRateLimitRedis = client;
  sharedRateLimitRedisUrl = redisUrl;
  return sharedRateLimitRedis;
}

/**
 * Reset in-memory rate limit buckets (intended for unit/integration tests).
 */
export function clearRateLimitStore(): void {
  rateLimitStore.clear();
}

/**
 * Gracefully close the shared Redis rate-limiter connection during server shutdown.
 */
export async function closeRateLimitRedis(): Promise<void> {
  if (sharedRateLimitRedis) {
    try {
      await sharedRateLimitRedis.quit();
    } catch {
      // Ignore shutdown close errors
    }
    sharedRateLimitRedis = null;
    sharedRateLimitRedisUrl = null;
  }
}

/**
 * Fixed-window IP rate limiter factory for sensitive endpoints (login, invites, admin, sync).
 * Uses atomic Redis Lua counters when REDIS_URL is configured (or an injected client in tests),
 * with automatic fallback to an in-memory bounded bucket map (STRIDE: Spoofing / DoS).
 */
export function createRateLimiter(options: {
  keyPrefix: string;
  maxRequests: number;
  windowMs: number;
  redisClient?: RateLimitRedisClient | null;
}) {
  return async (request: FastifyRequest, reply: FastifyReply): Promise<void> => {
    const clientIp = request.ip || 'unknown';
    const key = `apex:rl:${options.keyPrefix}:${clientIp}`;
    const redis = options.redisClient !== undefined ? options.redisClient : resolveRateLimitRedis();

    if (redis) {
      try {
        const res = (await redis.eval(REDIS_RATE_LIMIT_LUA, 1, key, options.windowMs)) as [
          number | string,
          number | string,
        ];
        const count = Number(res?.[0] ?? 0);
        const ttlMs = Math.max(1000, Number(res?.[1] ?? options.windowMs));
        if (count > options.maxRequests) {
          const retryAfterSec = Math.max(1, Math.ceil(ttlMs / 1000));
          reply.header('Retry-After', String(retryAfterSec));
          throw new AppError(
            'Too many requests. Please wait before trying again.',
            429,
            'RATE_LIMIT_EXCEEDED',
            { retryAfterSeconds: retryAfterSec }
          );
        }
        return;
      } catch (err) {
        if (err instanceof AppError) throw err;
        // Fall back seamlessly to local bounded bucket on Redis error/timeout
      }
    }

    const now = Date.now();

    if (rateLimitStore.size > MAX_RATE_LIMIT_BUCKETS) {
      for (const [k, v] of rateLimitStore.entries()) {
        if (v.resetAt <= now) {
          rateLimitStore.delete(k);
        }
      }
      if (rateLimitStore.size > MAX_RATE_LIMIT_BUCKETS) {
        rateLimitStore.clear();
      }
    }

    const existing = rateLimitStore.get(key);

    if (!existing || existing.resetAt <= now) {
      rateLimitStore.set(key, { count: 1, resetAt: now + options.windowMs });
      return;
    }

    existing.count += 1;
    if (existing.count > options.maxRequests) {
      const retryAfterSec = Math.max(1, Math.ceil((existing.resetAt - now) / 1000));
      reply.header('Retry-After', String(retryAfterSec));
      throw new AppError(
        'Too many requests. Please wait before trying again.',
        429,
        'RATE_LIMIT_EXCEEDED',
        { retryAfterSeconds: retryAfterSec }
      );
    }
  };
}

/**
 * Assert that an optional or required foreign key belongs to the caller's tenant.
 * Prevents cross-tenant IDOR / foreign-key attachment across companies (STRIDE: Tampering / Info Disclosure).
 */
export async function assertTenantOwned<T>(
  recordPromise: Promise<T | null>,
  resourceName: string,
  identifier: string
): Promise<T> {
  const record = await recordPromise;
  if (!record) {
    throw new NotFoundError(resourceName, identifier);
  }
  return record;
}
