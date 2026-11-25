import { useState, useEffect, useCallback, useRef } from 'react';
import { SchemaGraph, ConnectionStatus } from '../types/visualizer';
import { fetchSchema } from '../services/api';

export function useLiveDatabase() {
  const [schema, setSchema] = useState<SchemaGraph | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [connectionStatus, setConnectionStatus] = useState<ConnectionStatus>('reconnecting');
  const [recentChanges, setRecentChanges] = useState<{ table: string; delta: number; timestamp: number }[]>([]);
  const eventSourceRef = useRef<EventSource | null>(null);
  const reconnectTimeoutRef = useRef<NodeJS.Timeout | null>(null);

  const loadSchema = useCallback(async (refresh = false) => {
    try {
      const data = await fetchSchema(refresh);
      setSchema(data);
      setError(null);
    } catch (err: any) {
      setError(err.message || 'Failed to fetch schema');
    } finally {
      setLoading(false);
    }
  }, []);

  const connectSSE = useCallback(() => {
    if (eventSourceRef.current) {
      eventSourceRef.current.close();
    }

    setConnectionStatus('reconnecting');
    const sse = new EventSource('/api/events');
    eventSourceRef.current = sse;

    sse.onopen = () => {
      setConnectionStatus('connected');
      if (reconnectTimeoutRef.current) {
        clearTimeout(reconnectTimeoutRef.current);
        reconnectTimeoutRef.current = null;
      }
    };

    sse.addEventListener('counts_updated', (e) => {
      try {
        const payload = JSON.parse(e.data);
        if (payload.changes && Array.isArray(payload.changes)) {
          setSchema((prev) => {
            if (!prev) return prev;
            const updatedTables = prev.tables.map((t) => {
              const chg = payload.changes.find((c: any) => c.table === t.tableName);
              if (chg) {
                return { ...t, rowCount: chg.newCount };
              }
              return t;
            });
            const newTotal = updatedTables.reduce((sum, t) => sum + t.rowCount, 0);
            return {
              ...prev,
              tables: updatedTables,
              totalRecords: newTotal,
              lastUpdated: new Date().toISOString(),
            };
          });

          // Track recent changes for visual notification / badge pulses
          const newEntries = payload.changes.map((c: any) => ({
            table: c.table,
            delta: c.newCount - c.oldCount,
            timestamp: Date.now(),
          }));
          setRecentChanges((prev) => [...newEntries, ...prev].slice(0, 10));
        }
      } catch (err) {
        console.warn('Failed to parse SSE counts_updated:', err);
      }
    });

    sse.addEventListener('table_changed', (e) => {
      try {
        const payload = JSON.parse(e.data);
        setRecentChanges((prev) => [
          { table: payload.table, delta: payload.delta || 0, timestamp: Date.now() },
          ...prev.filter((p) => p.table !== payload.table),
        ].slice(0, 10));
      } catch {
        // ignore
      }
    });

    sse.addEventListener('schema_changed', () => {
      // Schema structure modified (e.g. migration) -> reload full schema
      loadSchema(true);
    });

    sse.onerror = () => {
      setConnectionStatus('offline');
      sse.close();
      if (!reconnectTimeoutRef.current) {
        reconnectTimeoutRef.current = setTimeout(() => {
          reconnectTimeoutRef.current = null;
          connectSSE();
        }, 3000);
      }
    };
  }, [loadSchema]);

  useEffect(() => {
    loadSchema();
    connectSSE();

    return () => {
      if (eventSourceRef.current) {
        eventSourceRef.current.close();
      }
      if (reconnectTimeoutRef.current) {
        clearTimeout(reconnectTimeoutRef.current);
      }
    };
  }, [loadSchema, connectSSE]);

  const refreshAll = useCallback(() => {
    loadSchema(true);
  }, [loadSchema]);

  return {
    schema,
    loading,
    error,
    connectionStatus,
    recentChanges,
    refreshAll,
  };
}
