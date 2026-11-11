import path from 'path';
import fs from 'fs';
import fastifyStatic from '@fastify/static';
import { FastifyInstance } from 'fastify';
import { buildApp } from '../../backend/src/app.js';

let cachedApp: FastifyInstance | null = null;
let initPromise: Promise<FastifyInstance> | null = null;

async function getApp(): Promise<FastifyInstance> {
  if (cachedApp) return cachedApp;
  if (!initPromise) {
    initPromise = (async () => {
      const app = await buildApp();

      // Serve built Flutter Web preview files in public/ without duplicating backend source
      const candidates = [
        path.resolve(process.cwd(), 'public'),
        path.resolve(process.cwd(), 'web-testing', 'public'),
        path.resolve(process.cwd(), '..', 'public'),
      ];
      const publicDir = candidates.find(
        (d) => fs.existsSync(d) && fs.existsSync(path.join(d, 'index.html'))
      );

      if (publicDir) {
        await app.register(fastifyStatic, {
          root: publicDir,
          prefix: '/',
          wildcard: false,
        });

        app.setNotFoundHandler((request, reply) => {
          const url = request.raw.url || '';
          if (!url.startsWith('/api') && !url.startsWith('/docs') && !url.startsWith('/health')) {
            return reply.sendFile('index.html', publicDir);
          }
          return reply.status(404).send({
            status: 404,
            code: 'NOT_FOUND',
            message: `Route ${request.method}:${request.url} not found`,
          });
        });
      }

      await app.ready();
      cachedApp = app;
      return app;
    })();
  }
  return initPromise;
}

export default async function handler(req: any, res: any) {
  try {
    const app = await getApp();

    let payload = req.body;
    if (payload !== undefined && payload !== null && typeof payload === 'object' && !Buffer.isBuffer(payload)) {
      payload = JSON.stringify(payload);
    }

    const response = await app.inject({
      method: req.method || 'GET',
      url: req.url || '/',
      headers: {
        ...req.headers,
        'content-type': req.headers?.['content-type'] || 'application/json',
      },
      payload,
    });

    for (const [key, value] of Object.entries(response.headers)) {
      if (value !== undefined) {
        res.setHeader(key, value as any);
      }
    }

    res.statusCode = response.statusCode;
    res.end(response.rawPayload);
  } catch (err: any) {
    console.error('Vercel API Handler Error:', err);
    res.statusCode = 500;
    res.setHeader('content-type', 'application/json');
    res.end(
      JSON.stringify({
        status: 500,
        code: 'SERVERLESS_INVOCATION_ERROR',
        message: err?.message || 'Serverless invocation error occurred.',
      })
    );
  }
}
