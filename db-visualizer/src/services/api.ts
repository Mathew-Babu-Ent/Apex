import { SchemaGraph, LearningJourney } from '../types/visualizer';

const API_BASE = '/api';

export async function fetchSchema(refresh = false): Promise<SchemaGraph> {
  const res = await fetch(`${API_BASE}/schema${refresh ? '?refresh=true' : ''}`);
  if (!res.ok) {
    throw new Error(`Failed to load schema: ${res.statusText}`);
  }
  return res.json();
}

export async function fetchJourneys(): Promise<LearningJourney[]> {
  const res = await fetch(`${API_BASE}/schema/journeys`);
  if (!res.ok) {
    throw new Error(`Failed to load journeys: ${res.statusText}`);
  }
  const data = await res.json();
  return data.journeys;
}

export interface TableDataResponse {
  tableName: string;
  rows: Record<string, any>[];
  totalCount: number;
  page: number;
  pageSize: number;
  totalPages: number;
  columns: any[];
  primaryKey: string;
}

export async function fetchTableData(
  tableName: string,
  options: {
    page?: number;
    pageSize?: number;
    sortField?: string;
    sortDir?: 'ASC' | 'DESC';
    search?: string;
    filterCol?: string;
    filterVal?: string;
  } = {}
): Promise<TableDataResponse> {
  const params = new URLSearchParams();
  if (options.page) params.set('page', options.page.toString());
  if (options.pageSize) params.set('pageSize', options.pageSize.toString());
  if (options.sortField) params.set('sortField', options.sortField);
  if (options.sortDir) params.set('sortDir', options.sortDir);
  if (options.search) params.set('search', options.search);
  if (options.filterCol && options.filterVal !== undefined) {
    params.set('filterCol', options.filterCol);
    params.set('filterVal', options.filterVal);
  }

  const res = await fetch(`${API_BASE}/tables/${tableName}/data?${params.toString()}`);
  if (!res.ok) {
    throw new Error(`Failed to load data for ${tableName}: ${res.statusText}`);
  }
  return res.json();
}

export async function fetchRecordDetail(tableName: string, id: string): Promise<{
  tableName: string;
  record: Record<string, any>;
  related: Record<string, any[]>;
}> {
  const res = await fetch(`${API_BASE}/tables/${tableName}/record/${encodeURIComponent(id)}`);
  if (!res.ok) {
    throw new Error(`Failed to load record: ${res.statusText}`);
  }
  return res.json();
}

export async function fetchHealth(): Promise<{
  status: string;
  database: { connected: boolean; latencyMs: number; dbName: string };
  liveClients: number;
  uptimeSeconds: number;
}> {
  const res = await fetch(`${API_BASE}/health`);
  if (!res.ok) {
    throw new Error('Health check failed');
  }
  return res.json();
}
