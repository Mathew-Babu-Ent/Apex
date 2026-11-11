import { describe, it, expect } from 'vitest';
import handler from '../../api/index.js';

class MockVercelResponse {
  statusCode = 200;
  headers: Record<string, string> = {};
  body = '';

  setHeader(key: string, value: string) {
    this.headers[key.toLowerCase()] = value;
  }

  end(payload?: any) {
    if (payload) {
      this.body = Buffer.isBuffer(payload) ? payload.toString('utf-8') : payload;
    }
  }
}

describe('Vercel Serverless Function Entrypoint (api/index.ts)', () => {
  it('handles GET /health and returns server readiness and uptime without throwing', async () => {
    const req = {
      method: 'GET',
      url: '/health',
      headers: { host: 'localhost:3000' },
    };
    const res = new MockVercelResponse();

    await handler(req, res);

    expect(res.statusCode).toBe(200);
    const parsed = JSON.parse(res.body);
    expect(parsed).toHaveProperty('status');
    expect(parsed).toHaveProperty('timestamp');
    expect(parsed).toHaveProperty('database');
  });

  it('handles GET /docs/json returning OpenAPI 3.0 specification for testers', async () => {
    const req = {
      method: 'GET',
      url: '/docs/json',
      headers: { host: 'localhost:3000' },
    };
    const res = new MockVercelResponse();

    await handler(req, res);

    expect(res.statusCode).toBe(200);
    const parsed = JSON.parse(res.body);
    expect(parsed.openapi).toMatch(/^3\./);
    expect(parsed.info.title).toContain('Apex');
  });
});
