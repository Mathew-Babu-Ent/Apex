import { describe, it, expect, beforeEach } from 'vitest';
import {
  clearRateLimitStore,
  createRateLimiter,
  RateLimitRedisClient,
} from '../../src/core/security/security.middleware.js';

function mockReq(ip = '203.0.113.10') {
  return { ip } as any;
}

function mockReply() {
  const headers: Record<string, string> = {};
  return {
    headers,
    header(k: string, v: string) {
      headers[k] = v;
      return this;
    },
  } as any;
}

describe('Distributed Redis Rate Limiter with Bounded In-Memory Fallback', () => {
  beforeEach(() => {
    clearRateLimitStore();
  });

  it('Enforces limit via atomic Redis Lua evaluation and sets Retry-After header when exceeded', async () => {
    const counts = new Map<string, number>();
    const fakeRedis: RateLimitRedisClient = {
      async eval(_script, _numkeys, key, windowMs) {
        const next = (counts.get(String(key)) ?? 0) + 1;
        counts.set(String(key), next);
        return [next, Number(windowMs)];
      },
      async quit() {
        return 'OK';
      },
    };

    const limiter = createRateLimiter({
      keyPrefix: 'redis-unit',
      maxRequests: 2,
      windowMs: 60_000,
      redisClient: fakeRedis,
    });

    const req = mockReq();
    const reply = mockReply();

    await expect(limiter(req, reply)).resolves.toBeUndefined();
    await expect(limiter(req, reply)).resolves.toBeUndefined();
    await expect(limiter(req, reply)).rejects.toMatchObject({
      statusCode: 429,
      code: 'RATE_LIMIT_EXCEEDED',
    });
    expect(reply.headers['Retry-After']).toBe('60');
  });

  it('Falls back seamlessly to in-memory bounded bucket when Redis errors', async () => {
    const failingRedis: RateLimitRedisClient = {
      async eval() {
        throw new Error('ECONNREFUSED redis');
      },
      async quit() {
        return 'OK';
      },
    };

    const limiter = createRateLimiter({
      keyPrefix: 'redis-fallback',
      maxRequests: 2,
      windowMs: 30_000,
      redisClient: failingRedis,
    });

    const req = mockReq('198.51.100.7');
    const reply = mockReply();

    await expect(limiter(req, reply)).resolves.toBeUndefined();
    await expect(limiter(req, reply)).resolves.toBeUndefined();
    await expect(limiter(req, reply)).rejects.toMatchObject({
      statusCode: 429,
      code: 'RATE_LIMIT_EXCEEDED',
    });
    expect(Number(reply.headers['Retry-After'])).toBeGreaterThan(0);
  });
});
