import { SystemHealthMetric, BroadcastAnnouncement, AdminAuditLog } from '../types/system';

export const initialSystemHealth: SystemHealthMetric[] = [
  {
    serviceName: 'PostgreSQL Database Cluster',
    category: 'DATABASE',
    status: 'HEALTHY',
    latencyMs: 4,
    uptimePct: 99.98,
    details: '28 active relational tables, serializable isolation active',
    lastChecked: new Date().toISOString(),
  },
  {
    serviceName: 'Fastify High-Speed API Gateway',
    category: 'API',
    status: 'HEALTHY',
    latencyMs: 12,
    uptimePct: 99.99,
    details: 'Node.js v24.22.1 on port 3000, 0 error rate',
    lastChecked: new Date().toISOString(),
  },
  {
    serviceName: 'BullMQ Outbox Event Worker',
    category: 'QUEUE',
    status: 'HEALTHY',
    latencyMs: 6,
    uptimePct: 100.0,
    details: 'Outbox queue size: 0 pending, worker ready',
    lastChecked: new Date().toISOString(),
  },
  {
    serviceName: 'Redis Cache & Session Store',
    category: 'QUEUE',
    status: 'HEALTHY',
    latencyMs: 2,
    uptimePct: 99.99,
    details: 'Connection pool active',
    lastChecked: new Date().toISOString(),
  },
  {
    serviceName: 'WhatsApp Outbox & E-Invoice Delivery',
    category: 'OUTBOX',
    status: 'HEALTHY',
    latencyMs: 140,
    uptimePct: 99.85,
    details: 'NBR QR code PDF generator ready',
    lastChecked: new Date().toISOString(),
  },
];

export const initialAnnouncements: BroadcastAnnouncement[] = [];

export const initialAuditLogs: AdminAuditLog[] = [];
