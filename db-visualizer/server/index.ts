import express from 'express';
import cors from 'cors';
import path from 'path';
import fs from 'fs';
import { fileURLToPath } from 'url';
import { schemaRouter } from './routes/schema.js';
import { tablesRouter } from './routes/tables.js';
import { eventsRouter } from './routes/events.js';
import { healthRouter } from './routes/health.js';
import { startLiveDetector } from './liveDetector.js';
import { checkConnection } from './db.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const app = express();
const PORT = parseInt(process.env.VISUALIZER_PORT || '5055', 10);

app.use(cors());
app.use(express.json());

// API Routes
app.use('/api/schema', schemaRouter);
app.use('/api/tables', tablesRouter);
app.use('/api/events', eventsRouter);
app.use('/api/health', healthRouter);

// Serve frontend build if dist exists
const distPath = path.resolve(__dirname, '..', 'dist');
if (fs.existsSync(distPath)) {
  app.use(express.static(distPath));
  app.get('*', (req, res, next) => {
    if (req.path.startsWith('/api')) {
      return next();
    }
    res.sendFile(path.resolve(distPath, 'index.html'));
  });
}

async function startServer() {
  console.log('🔍 Checking connection to Apex database...');
  const conn = await checkConnection();

  if (conn.connected) {
    console.log(`✅ Connected to database '${conn.dbName}' in ${conn.latencyMs}ms`);
  } else {
    console.warn('⚠️ Could not connect to database immediately. Will retry in background.');
  }

  // Start live change detector
  await startLiveDetector();

  app.listen(PORT, '0.0.0.0', () => {
    console.log(`🚀 Apex Database Visualizer API running on http://localhost:${PORT}`);
    console.log(`📡 Real-time SSE stream available at http://localhost:${PORT}/api/events`);
    console.log(`📊 Schema endpoint: http://localhost:${PORT}/api/schema`);
  });
}

startServer().catch((err) => {
  console.error('Fatal error starting visualizer server:', err);
  process.exit(1);
});
