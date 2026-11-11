import { loadBackendEnv } from './core/config/env.js';
import { buildApp } from './app.js';
import { rawPrisma } from './core/database/prisma.client.js';

loadBackendEnv();

const PORT = parseInt(process.env.PORT || '3000', 10);
const HOST = process.env.HOST || '0.0.0.0';

async function start() {
  const app = await buildApp();

  try {
    await app.listen({ port: PORT, host: HOST });
    app.log.info(`🚀 Apex Backend Server listening on http://localhost:${PORT}`);
    app.log.info(`📖 Interactive Swagger Documentation: http://localhost:${PORT}/docs`);
    app.log.info(`💓 Healthcheck Endpoint: http://localhost:${PORT}/health`);
  } catch (err) {
    app.log.error(err);
    process.exit(1);
  }

  // Graceful Shutdown
  const signals: NodeJS.Signals[] = ['SIGINT', 'SIGTERM'];
  for (const signal of signals) {
    process.on(signal, async () => {
      app.log.info(`Received ${signal}. Gracefully shutting down...`);
      await app.close();
      await rawPrisma.$disconnect();
      process.exit(0);
    });
  }
}

start();
