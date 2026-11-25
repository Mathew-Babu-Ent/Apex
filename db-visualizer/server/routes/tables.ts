import { Router } from 'express';
import { query } from '../db.js';
import { extractSchema } from '../schemaExtractor.js';

export const tablesRouter = Router();

const SENSITIVE_COLUMN_PATTERNS = [
  /password/i,
  /secret/i,
  /token/i,
  /hash/i,
  /private/i,
  /mfa_secret/i,
];

function maskSensitiveFields(row: Record<string, any>): Record<string, any> {
  const masked: Record<string, any> = {};
  for (const [key, value] of Object.entries(row)) {
    const isSensitive = SENSITIVE_COLUMN_PATTERNS.some(pat => pat.test(key));
    if (isSensitive && value !== null && value !== undefined) {
      masked[key] = '•••••••• (Masked for Security)';
    } else {
      masked[key] = value;
    }
  }
  return masked;
}

// GET /api/tables/:tableName/data
tablesRouter.get('/:tableName/data', async (req, res) => {
  try {
    const { tableName } = req.params;
    const schema = await extractSchema();
    const tableMeta = schema.tables.find(t => t.tableName === tableName);

    if (!tableMeta) {
      res.status(404).json({ error: `Table '${tableName}' not found in public database schema.` });
      return;
    }

    const page = Math.max(1, parseInt(req.query.page as string, 10) || 1);
    const pageSize = Math.min(100, Math.max(5, parseInt(req.query.pageSize as string, 10) || 25));
    const offset = (page - 1) * pageSize;

    const sortField = (req.query.sortField as string) || tableMeta.primaryKey || 'created_at';
    const sortDir = (req.query.sortDir as string)?.toUpperCase() === 'DESC' ? 'DESC' : 'ASC';

    // Verify sort field belongs to this table to prevent injection
    const validSortCol = tableMeta.columns.find(c => c.name === sortField);
    const safeSortField = validSortCol ? validSortCol.name : tableMeta.primaryKey;

    const search = (req.query.search as string)?.trim();
    const filterCol = req.query.filterCol as string;
    const filterVal = req.query.filterVal as string;

    const whereClauses: string[] = [];
    const queryParams: any[] = [];

    // Filter by specific column (e.g. FK drill-down)
    if (filterCol && filterVal !== undefined) {
      const validFilterCol = tableMeta.columns.find(c => c.name === filterCol);
      if (validFilterCol) {
        queryParams.push(filterVal);
        whereClauses.push(`"${validFilterCol.name}"::text = $${queryParams.length}`);
      }
    }

    // Text search across text/varchar/uuid columns
    if (search) {
      const searchableCols = tableMeta.columns
        .filter(c => ['text', 'varchar', 'uuid', 'character varying'].includes(c.dataType.toLowerCase()))
        .slice(0, 5); // search top 5 text columns

      if (searchableCols.length > 0) {
        queryParams.push(`%${search}%`);
        const searchParamIdx = queryParams.length;
        const searchOrs = searchableCols.map(c => `"${c.name}"::text ILIKE $${searchParamIdx}`).join(' OR ');
        whereClauses.push(`(${searchOrs})`);
      }
    }

    const whereSql = whereClauses.length > 0 ? `WHERE ${whereClauses.join(' AND ')}` : '';

    // Count query
    const countSql = `SELECT COUNT(*)::int as count FROM "${tableMeta.tableName}" ${whereSql};`;
    const countRes = await query(countSql, queryParams);
    const totalCount = countRes.rows[0]?.count ?? 0;

    // Data query
    const dataSql = `
      SELECT * 
      FROM "${tableMeta.tableName}"
      ${whereSql}
      ORDER BY "${safeSortField}" ${sortDir}
      LIMIT $${queryParams.length + 1} OFFSET $${queryParams.length + 2};
    `;

    const dataParams = [...queryParams, pageSize, offset];
    const dataRes = await query(dataSql, dataParams);

    const safeRows = dataRes.rows.map(maskSensitiveFields);

    res.json({
      tableName,
      rows: safeRows,
      totalCount,
      page,
      pageSize,
      totalPages: Math.ceil(totalCount / pageSize),
      columns: tableMeta.columns,
      primaryKey: tableMeta.primaryKey,
    });
  } catch (err: any) {
    res.status(500).json({ error: 'Failed to retrieve table data', details: err.message });
  }
});

// GET /api/tables/:tableName/record/:id
tablesRouter.get('/:tableName/record/:id', async (req, res) => {
  try {
    const { tableName, id } = req.params;
    const schema = await extractSchema();
    const tableMeta = schema.tables.find(t => t.tableName === tableName);

    if (!tableMeta) {
      res.status(404).json({ error: `Table '${tableName}' not found.` });
      return;
    }

    const pkCol = tableMeta.primaryKey;
    const recordSql = `SELECT * FROM "${tableName}" WHERE "${pkCol}"::text = $1 LIMIT 1;`;
    const recordRes = await query(recordSql, [id]);

    if (recordRes.rows.length === 0) {
      res.status(404).json({ error: `Record with ${pkCol} = '${id}' not found in ${tableName}.` });
      return;
    }

    const mainRecord = maskSensitiveFields(recordRes.rows[0]);

    // Find related incoming child records (e.g. if viewing a sale, find sale_lines and sale_payments)
    const incomingRelations = schema.relationships.filter(r => r.toTable === tableName);
    const relatedData: Record<string, any[]> = {};

    for (const rel of incomingRelations) {
      try {
        const childSql = `SELECT * FROM "${rel.fromTable}" WHERE "${rel.fromColumn}"::text = $1 LIMIT 10;`;
        const childRes = await query(childSql, [id]);
        if (childRes.rows.length > 0) {
          relatedData[rel.fromTable] = childRes.rows.map(maskSensitiveFields);
        }
      } catch {
        // continue if relation query fails
      }
    }

    res.json({
      tableName,
      record: mainRecord,
      related: relatedData,
    });
  } catch (err: any) {
    res.status(500).json({ error: 'Failed to retrieve record', details: err.message });
  }
});
