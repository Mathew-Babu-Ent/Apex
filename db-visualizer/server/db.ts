import pg from 'pg';
import dotenv from 'dotenv';
import path from 'path';
import fs from 'fs';
import { fileURLToPath } from 'url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

// Find and load backend env files
function loadEnv() {
  const possiblePaths = [
    path.resolve(__dirname, '..', '..', 'backend', '.env.local'),
    path.resolve(__dirname, '..', '..', 'backend', '.env'),
    path.resolve(__dirname, '..', '.env.local'),
    path.resolve(__dirname, '..', '.env'),
  ];

  for (const envPath of possiblePaths) {
    if (fs.existsSync(envPath)) {
      dotenv.config({ path: envPath, override: false });
    }
  }
}

loadEnv();

const rawUrl = process.env.DATABASE_URL || process.env.DATABASE_URL_UNPOOLED || '';

if (!rawUrl) {
  console.warn('⚠️ No DATABASE_URL found in environment files.');
}

// Clean and normalize connection string for pg
function getPoolConfig(connectionString: string): pg.PoolConfig {
  if (!connectionString) {
    return { connectionString: 'postgres://localhost:5432/apex_dev' };
  }

  const isRemote = connectionString.includes('neon.tech') || 
                   connectionString.includes('compute.amazonaws.com') ||
                   connectionString.includes('railway.app') ||
                   connectionString.includes('supabase.co');

  return {
    connectionString,
    ssl: isRemote ? { rejectUnauthorized: false } : undefined,
    max: 10,
    idleTimeoutMillis: 30000,
    connectionTimeoutMillis: 10000,
  };
}

export const pool = new pg.Pool(getPoolConfig(rawUrl));

pool.on('error', (err) => {
  console.error('Unexpected error on idle PostgreSQL client:', err);
});

export async function query<T extends pg.QueryResultRow = any>(text: string, params: any[] = []): Promise<pg.QueryResult<T>> {
  const start = Date.now();
  try {
    const res = await pool.query(text, params);
    return res;
  } catch (err: any) {
    console.error('Database query error:', { text, error: err.message });
    throw err;
  }
}

export async function checkConnection(): Promise<{ connected: boolean; latencyMs: number; dbName: string }> {
  const start = Date.now();
  try {
    const res = await pool.query('SELECT current_database() as db_name, NOW() as current_time;');
    const latencyMs = Date.now() - start;
    return {
      connected: true,
      latencyMs,
      dbName: res.rows[0]?.db_name || 'unknown',
    };
  } catch (err: any) {
    return {
      connected: false,
      latencyMs: Date.now() - start,
      dbName: 'disconnected',
    };
  }
}
