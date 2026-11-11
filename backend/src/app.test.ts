import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { FastifyInstance } from 'fastify';
import { buildApp } from './app.js';
import { rawPrisma } from './core/database/prisma.client.js';

describe('Fastify Application & Health Endpoint', () => {
  let app: FastifyInstance;

  beforeAll(async () => {
    app = await buildApp();
    await app.ready();
  });

  afterAll(async () => {
    await app.close();
    await rawPrisma.$disconnect();
  });

  it('GET /health returns 200 OK and verifies PostgreSQL connection', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/health',
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.status).toBe('ok');
    expect(body.database.status).toBe('connected');
    expect(typeof body.database.latencyMs).toBe('number');
    expect(body.database.latencyMs).toBeGreaterThanOrEqual(0);
  });

  it('GET /docs returns 200 OK and serves Swagger HTML', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/docs/',
    });

    expect(res.statusCode).toBe(200);
    expect(res.headers['content-type']).toContain('text/html');
  });

  it('GET /docs/json returns OpenAPI 3.0 JSON specification', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/docs/json',
    });

    expect(res.statusCode).toBe(200);
    const schema = res.json();
    expect(schema.openapi).toBeDefined();
    expect(schema.info.title).toBe('Apex Financial OS & POS API');
  });
});
