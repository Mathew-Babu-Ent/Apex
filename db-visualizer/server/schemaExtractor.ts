import { query } from './db.js';
import { DOMAINS, TABLE_CONFIGS, RELATIONSHIP_EXPLANATIONS } from './domainMetadata.js';
import { ColumnMeta, RelationshipMeta, TableMeta, SchemaGraph, DomainCategory } from './types.js';

let cachedSchema: SchemaGraph | null = null;
let lastFetchTime = 0;
const CACHE_TTL_MS = 2000; // 2 seconds cache for snappy performance

export async function extractSchema(forceRefresh = false): Promise<SchemaGraph> {
  const now = Date.now();
  if (cachedSchema && !forceRefresh && (now - lastFetchTime < CACHE_TTL_MS)) {
    return cachedSchema;
  }

  // 1. Fetch tables
  const tablesResult = await query<{ table_name: string }>(`
    SELECT table_name 
    FROM information_schema.tables 
    WHERE table_schema = 'public' 
      AND table_type = 'BASE TABLE'
      AND table_name != '_prisma_migrations'
    ORDER BY table_name;
  `);

  const tableNames = tablesResult.rows.map(r => r.table_name);

  // 2. Fetch Primary Keys
  const pkResult = await query<{ table_name: string; pk_column: string }>(`
    SELECT
      tc.table_name,
      kcu.column_name AS pk_column
    FROM 
      information_schema.table_constraints AS tc 
      JOIN information_schema.key_column_usage AS kcu
        ON tc.constraint_name = kcu.constraint_name
        AND tc.table_schema = kcu.table_schema
    WHERE tc.constraint_type = 'PRIMARY KEY' AND tc.table_schema = 'public'
    ORDER BY tc.table_name;
  `);

  const pkMap = new Map<string, string>();
  for (const row of pkResult.rows) {
    pkMap.set(row.table_name, row.pk_column);
  }

  // 3. Fetch Foreign Keys
  const fkResult = await query<{
    source_table: string;
    source_column: string;
    target_table: string;
    target_column: string;
    constraint_name: string;
  }>(`
    SELECT
      tc.table_name AS source_table,
      kcu.column_name AS source_column,
      ccu.table_name AS target_table,
      ccu.column_name AS target_column,
      tc.constraint_name
    FROM 
      information_schema.table_constraints AS tc 
      JOIN information_schema.key_column_usage AS kcu
        ON tc.constraint_name = kcu.constraint_name
        AND tc.table_schema = kcu.table_schema
      JOIN information_schema.constraint_column_usage AS ccu
        ON ccu.constraint_name = tc.constraint_name
        AND ccu.table_schema = tc.table_schema
    WHERE tc.constraint_type = 'FOREIGN KEY' AND tc.table_schema = 'public'
    ORDER BY tc.table_name, kcu.column_name;
  `);

  // 4. Fetch Columns
  const columnsResult = await query<{
    table_name: string;
    column_name: string;
    data_type: string;
    udt_name: string;
    is_nullable: string;
    column_default: string | null;
  }>(`
    SELECT 
      table_name,
      column_name,
      data_type,
      udt_name,
      is_nullable,
      column_default
    FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name != '_prisma_migrations'
    ORDER BY table_name, ordinal_position;
  `);

  // 5. Fetch Row Counts concurrently
  const countPromises = tableNames.map(async (tbl) => {
    try {
      const res = await query(`SELECT COUNT(*)::int as count FROM "${tbl}";`);
      return { table: tbl, count: res.rows[0]?.count ?? 0 };
    } catch {
      return { table: tbl, count: 0 };
    }
  });

  const rowCounts = await Promise.all(countPromises);
  const countMap = new Map<string, number>();
  let totalRecords = 0;
  for (const rc of rowCounts) {
    countMap.set(rc.table, rc.count);
    totalRecords += rc.count;
  }

  // Group columns by table
  const tableColumnsMap = new Map<string, ColumnMeta[]>();

  for (const col of columnsResult.rows) {
    const isPk = pkMap.get(col.table_name) === col.column_name;
    const fkMatch = fkResult.rows.find(
      fk => fk.source_table === col.table_name && fk.source_column === col.column_name
    );

    const cfg = TABLE_CONFIGS[col.table_name];
    const customDesc = cfg?.columnDescriptions?.[col.column_name];

    let desc = customDesc;
    if (!desc) {
      if (isPk) desc = 'Unique identifier (Primary Key) for this record.';
      else if (fkMatch) desc = `Link (Foreign Key) to ${fkMatch.target_table}.${fkMatch.target_column}.`;
      else if (col.column_name === 'created_at') desc = 'Timestamp when this record was originally created.';
      else if (col.column_name === 'updated_at') desc = 'Timestamp when this record was last modified.';
      else if (col.column_name === 'company_id') desc = 'Multi-tenant ID linking this record to its owning company.';
      else desc = `Stores ${col.column_name.replace(/_/g, ' ')} (${col.udt_name}).`;
    }

    const colMeta: ColumnMeta = {
      name: col.column_name,
      type: col.udt_name,
      dataType: col.data_type,
      isPrimaryKey: isPk,
      isForeignKey: !!fkMatch,
      foreignKeyTarget: fkMatch
        ? { table: fkMatch.target_table, column: fkMatch.target_column }
        : undefined,
      isNullable: col.is_nullable === 'YES',
      defaultValue: col.column_default,
      description: desc,
    };

    if (!tableColumnsMap.has(col.table_name)) {
      tableColumnsMap.set(col.table_name, []);
    }
    tableColumnsMap.get(col.table_name)!.push(colMeta);
  }

  // Build Tables
  const tables: TableMeta[] = tableNames.map(tbl => {
    const cfg = TABLE_CONFIGS[tbl] || {
      friendlyName: tbl.replace(/_/g, ' ').replace(/\b\w/g, l => l.toUpperCase()),
      domain: 'audit' as DomainCategory,
      description: `Stores database records for ${tbl}.`,
      purpose: 'System operational table.',
    };

    const domainObj = DOMAINS.find(d => d.id === cfg.domain) || DOMAINS[5];
    const fksForTable = fkResult.rows
      .filter(fk => fk.source_table === tbl)
      .map(fk => ({
        column: fk.source_column,
        targetTable: fk.target_table,
        targetColumn: fk.target_column,
        targetFriendlyName: TABLE_CONFIGS[fk.target_table]?.friendlyName || fk.target_table,
      }));

    return {
      tableName: tbl,
      friendlyName: cfg.friendlyName,
      domain: cfg.domain,
      domainLabel: domainObj.name,
      domainColor: domainObj.color,
      description: cfg.description,
      purpose: cfg.purpose,
      rowCount: countMap.get(tbl) || 0,
      columns: tableColumnsMap.get(tbl) || [],
      primaryKey: pkMap.get(tbl) || 'id',
      foreignKeys: fksForTable,
    };
  });

  // Build Relationships
  const relationships: RelationshipMeta[] = fkResult.rows
    .filter(fk => tableNames.includes(fk.source_table) && tableNames.includes(fk.target_table))
    .map(fk => {
      const pairKey = `${fk.source_table}->${fk.target_table}`;
      const revPairKey = `${fk.target_table}->${fk.source_table}`;

      const explanation = 
        RELATIONSHIP_EXPLANATIONS[pairKey] ||
        RELATIONSHIP_EXPLANATIONS[revPairKey] ||
        `Each row in "${TABLE_CONFIGS[fk.source_table]?.friendlyName || fk.source_table}" connects to a corresponding record in "${TABLE_CONFIGS[fk.target_table]?.friendlyName || fk.target_table}" via ${fk.source_column}.`;

      return {
        id: `${fk.source_table}.${fk.source_column}->${fk.target_table}.${fk.target_column}`,
        fromTable: fk.source_table,
        fromColumn: fk.source_column,
        toTable: fk.target_table,
        toColumn: fk.target_column,
        cardinality: 'N:1',
        label: fk.source_column.replace(/_id$/, '').replace(/_/g, ' '),
        explanation,
      };
    });

  cachedSchema = {
    tables,
    relationships,
    domains: DOMAINS,
    totalTables: tables.length,
    totalRecords,
    lastUpdated: new Date().toISOString(),
  };

  lastFetchTime = now;
  return cachedSchema;
}

export function updateCachedRowCount(tableName: string, count: number): void {
  if (!cachedSchema) return;
  const table = cachedSchema.tables.find(t => t.tableName === tableName);
  if (table) {
    const diff = count - table.rowCount;
    table.rowCount = count;
    cachedSchema.totalRecords += diff;
    cachedSchema.lastUpdated = new Date().toISOString();
  }
}
