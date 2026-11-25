import { Router } from 'express';
import { checkConnection } from '../db.js';
import { getConnectedClientCount } from '../liveDetector.js';

export const healthRouter = Router();

// GET /api/health
healthRouter.get('/', async (req, res) => {
  const conn = await checkConnection();
  res.json({
    status: conn.connected ? 'healthy' : 'degraded',
    database: {
      connected: conn.connected,
      latencyMs: conn.latencyMs,
      dbName: conn.dbName,
    },
    liveClients: getConnectedClientCount(),
    uptimeSeconds: Math.floor(process.uptime()),
    timestamp: new Date().toISOString(),
  });
});
