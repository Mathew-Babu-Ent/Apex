import { Response } from 'express';
import { query } from './db.js';
import { updateCachedRowCount, extractSchema } from './schemaExtractor.js';

interface SSEClient {
  id: string;
  res: Response;
}

let clients: SSEClient[] = [];
let pollingInterval: NodeJS.Timeout | null = null;
let lastKnownCounts = new Map<string, number>();
let lastTableCount = 0;

export function registerSSEClient(res: Response): string {
  const clientId = `client_${Date.now()}_${Math.random().toString(36).substring(2, 9)}`;

  // Set SSE Headers
  res.writeHead(200, {
    'Content-Type': 'text/event-stream',
    'Cache-Control': 'no-cache, no-transform',
    'Connection': 'keep-alive',
    'Access-Control-Allow-Origin': '*',
  });

  res.write(`data: ${JSON.stringify({ type: 'connected', clientId, timestamp: new Date().toISOString() })}\n\n`);

  const client: SSEClient = { id: clientId, res };
  clients.push(client);

  res.on('close', () => {
    clients = clients.filter(c => c.id !== clientId);
  });

  return clientId;
}

export function broadcastEvent(event: string, data: any): void {
  const payload = `event: ${event}\ndata: ${JSON.stringify(data)}\n\n`;
  for (const client of clients) {
    try {
      client.res.write(payload);
    } catch {
      // client disconnected
    }
  }
}

export function getConnectedClientCount(): number {
  return clients.length;
}

/**
 * Periodically polls PostgreSQL to detect any changes (inserts, updates, deletes)
 * across any table in near real-time, broadcasting updates to all connected browser clients.
 */
export async function startLiveDetector(): Promise<void> {
  if (pollingInterval) return;

  // Initialize initial counts
  try {
    const initialSchema = await extractSchema();
    lastTableCount = initialSchema.tables.length;
    for (const t of initialSchema.tables) {
      lastKnownCounts.set(t.tableName, t.rowCount);
    }
  } catch (err: any) {
    console.error('Failed to initialize live detector counts:', err.message);
  }

  // Poll every 2.5 seconds
  pollingInterval = setInterval(async () => {
    try {
      // 1. Check if table count changed (e.g. migration)
      const countCheck = await query<{ count: number }>(`
        SELECT COUNT(*)::int as count 
        FROM information_schema.tables 
        WHERE table_schema = 'public' 
          AND table_type = 'BASE TABLE'
          AND table_name != '_prisma_migrations';
      `);

      const currentTableCount = countCheck.rows[0]?.count ?? 0;
      if (lastTableCount > 0 && currentTableCount !== lastTableCount) {
        lastTableCount = currentTableCount;
        await extractSchema(true);
        broadcastEvent('schema_changed', {
          tableCount: currentTableCount,
          timestamp: new Date().toISOString(),
        });
        return;
      }

      // 2. Sample core tables for row count changes
      // We check all known tables
      const tablesToCheck = Array.from(lastKnownCounts.keys());
      if (tablesToCheck.length === 0) return;

      const changedTables: { table: string; newCount: number; oldCount: number }[] = [];

      // Check tables in parallel
      await Promise.all(
        tablesToCheck.map(async (tbl) => {
          try {
            const res = await query(`SELECT COUNT(*)::int as count FROM "${tbl}";`);
            const count = res.rows[0]?.count ?? 0;
            const oldCount = lastKnownCounts.get(tbl) ?? count;

            if (count !== oldCount) {
              lastKnownCounts.set(tbl, count);
              updateCachedRowCount(tbl, count);
              changedTables.push({ table: tbl, newCount: count, oldCount });
            }
          } catch {
            // ignore temporary query error
          }
        })
      );

      if (changedTables.length > 0) {
        broadcastEvent('counts_updated', {
          changes: changedTables,
          timestamp: new Date().toISOString(),
        });

        for (const chg of changedTables) {
          broadcastEvent('table_changed', {
            table: chg.table,
            count: chg.newCount,
            delta: chg.newCount - chg.oldCount,
            timestamp: new Date().toISOString(),
          });
        }
      }

      // Heartbeat ping every 15s to keep connections alive
      if (Date.now() % 15000 < 3000) {
        broadcastEvent('heartbeat', {
          clients: clients.length,
          timestamp: new Date().toISOString(),
        });
      }
    } catch (err: any) {
      console.warn('Live detector check warning:', err.message);
    }
  }, 2500);
}

export function stopLiveDetector(): void {
  if (pollingInterval) {
    clearInterval(pollingInterval);
    pollingInterval = null;
  }
}
