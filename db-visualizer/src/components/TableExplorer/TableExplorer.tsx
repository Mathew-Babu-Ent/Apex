import React, { useState, useEffect, useCallback } from 'react';
import {
  Search,
  RefreshCw,
  ChevronLeft,
  ChevronRight,
  ChevronsLeft,
  ChevronsRight,
  ArrowUpDown,
  ArrowUp,
  ArrowDown,
  Key,
  Link as LinkIcon,
  Filter,
  X,
  ExternalLink,
  Layers,
  Database,
} from 'lucide-react';
import { SchemaGraph, TableMeta, ColumnMeta } from '../../types/visualizer';
import { fetchTableData, TableDataResponse } from '../../services/api';
import { RecordInspector } from './RecordInspector';

interface TableExplorerProps {
  schema: SchemaGraph;
  selectedTable: string;
  onSelectTable: (tableName: string) => void;
  initialFilter?: { col: string; val: string } | null;
  onClearInitialFilter?: () => void;
}

export const TableExplorer: React.FC<TableExplorerProps> = ({
  schema,
  selectedTable,
  onSelectTable,
  initialFilter,
  onClearInitialFilter,
}) => {
  const [tableSearch, setTableSearch] = useState('');
  const [dataSearch, setDataSearch] = useState('');
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(25);
  const [sortField, setSortField] = useState<string>('created_at');
  const [sortDir, setSortDir] = useState<'ASC' | 'DESC'>('DESC');
  const [tableData, setTableData] = useState<TableDataResponse | null>(null);
  const [loading, setLoading] = useState(false);
  const [activeFilter, setActiveFilter] = useState<{ col: string; val: string } | null>(
    initialFilter || null
  );
  const [inspectingRecordId, setInspectingRecordId] = useState<string | null>(null);

  // Sync initial filter from props
  useEffect(() => {
    if (initialFilter) {
      setActiveFilter(initialFilter);
      setPage(1);
    }
  }, [initialFilter]);

  const currentTableMeta = React.useMemo(() => {
    return schema.tables.find((t) => t.tableName === selectedTable) || schema.tables[0];
  }, [schema.tables, selectedTable]);

  // Load table data
  const loadData = useCallback(async () => {
    if (!currentTableMeta) return;
    setLoading(true);
    try {
      const data = await fetchTableData(currentTableMeta.tableName, {
        page,
        pageSize,
        sortField,
        sortDir,
        search: dataSearch.trim() || undefined,
        filterCol: activeFilter?.col,
        filterVal: activeFilter?.val,
      });
      setTableData(data);
    } catch (err) {
      console.error('Failed to load table data:', err);
    } finally {
      setLoading(false);
    }
  }, [currentTableMeta, page, pageSize, sortField, sortDir, dataSearch, activeFilter]);

  useEffect(() => {
    loadData();
  }, [loadData]);

  // Reset page when table changes
  const handleSelectTable = (tbl: string) => {
    onSelectTable(tbl);
    setPage(1);
    setDataSearch('');
    setActiveFilter(null);
    setInspectingRecordId(null);
    if (onClearInitialFilter) onClearInitialFilter();
  };

  // Toggle sort
  const handleSort = (colName: string) => {
    if (sortField === colName) {
      setSortDir(sortDir === 'ASC' ? 'DESC' : 'ASC');
    } else {
      setSortField(colName);
      setSortDir('ASC');
    }
    setPage(1);
  };

  // Navigate to foreign key record
  const handleNavigateForeignKey = (targetTable: string, targetId: string) => {
    onSelectTable(targetTable);
    setActiveFilter({ col: 'id', val: targetId });
    setPage(1);
  };

  // Filter tables in left sidebar
  const filteredSidebarTables = React.useMemo(() => {
    const q = tableSearch.toLowerCase().trim();
    if (!q) return schema.tables;
    return schema.tables.filter(
      (t) =>
        t.tableName.toLowerCase().includes(q) ||
        t.friendlyName.toLowerCase().includes(q) ||
        t.domainLabel.toLowerCase().includes(q)
    );
  }, [schema.tables, tableSearch]);

  // Group sidebar tables by domain
  const domainGroupedTables = React.useMemo(() => {
    const groups: Record<string, TableMeta[]> = {};
    for (const d of schema.domains) {
      groups[d.id] = [];
    }
    for (const t of filteredSidebarTables) {
      if (groups[t.domain]) {
        groups[t.domain].push(t);
      }
    }
    return groups;
  }, [schema.domains, filteredSidebarTables]);

  return (
    <div className="flex h-[calc(100vh-3.5rem)] w-full overflow-hidden bg-[#090d16] text-slate-100 select-none">
      {/* Left Sidebar: Tables List */}
      <aside className="w-64 md:w-72 border-r border-slate-800 bg-[#0b0f19] flex flex-col shrink-0">
        <div className="p-3 border-b border-slate-800">
          <div className="relative">
            <Search className="w-3.5 h-3.5 text-slate-500 absolute left-2.5 top-2.5 pointer-events-none" />
            <input
              type="text"
              value={tableSearch}
              onChange={(e) => setTableSearch(e.target.value)}
              placeholder="Filter tables..."
              className="w-full bg-slate-900 border border-slate-800 focus:border-cyan-500 text-xs rounded-lg pl-8 pr-2.5 py-1.5 text-slate-200 placeholder-slate-500 focus:outline-none"
            />
          </div>
        </div>

        {/* Tables grouped by domain */}
        <div className="flex-1 overflow-y-auto p-2 space-y-3">
          {schema.domains.map((dom) => {
            const domTables = domainGroupedTables[dom.id] || [];
            if (domTables.length === 0) return null;

            return (
              <div key={dom.id} className="space-y-1">
                <div className="flex items-center space-x-1.5 px-2 py-1 text-[10px] font-mono uppercase tracking-wider text-slate-400">
                  <span
                    className="w-1.5 h-1.5 rounded-full"
                    style={{ backgroundColor: dom.color }}
                  />
                  <span>{dom.name}</span>
                </div>

                <div className="space-y-0.5">
                  {domTables.map((t) => {
                    const isSelected = t.tableName === selectedTable;
                    return (
                      <button
                        key={t.tableName}
                        onClick={() => handleSelectTable(t.tableName)}
                        className={`w-full px-2.5 py-1.5 rounded-lg text-left text-xs flex items-center justify-between transition-colors ${
                          isSelected
                            ? 'bg-slate-800 text-white font-medium border border-slate-700/80 shadow-sm'
                            : 'text-slate-400 hover:text-slate-200 hover:bg-slate-900'
                        }`}
                      >
                        <div className="truncate pr-2">
                          <div className={isSelected ? 'text-cyan-300' : 'text-slate-200'}>
                            {t.friendlyName}
                          </div>
                          <div className="font-mono text-[10px] text-slate-500">{t.tableName}</div>
                        </div>

                        <span className="text-[10px] font-mono px-1.5 py-0.5 rounded bg-slate-950/60 text-slate-400 border border-slate-800/80 shrink-0">
                          {t.rowCount}
                        </span>
                      </button>
                    );
                  })}
                </div>
              </div>
            );
          })}
        </div>
      </aside>

      {/* Main Table Explorer Canvas */}
      <main className="flex-1 flex flex-col overflow-hidden relative">
        {/* Table Header Bar */}
        <div className="h-14 border-b border-slate-800 bg-slate-950/40 px-4 flex items-center justify-between shrink-0">
          <div className="flex items-center space-x-3">
            <div>
              <div className="flex items-center space-x-2">
                <h2 className="text-base font-bold text-white leading-tight">
                  {currentTableMeta.friendlyName}
                </h2>
                <span className="font-mono text-xs text-slate-400">({currentTableMeta.tableName})</span>
                <span
                  className="text-[10px] uppercase font-mono px-2 py-0.5 rounded-md font-semibold"
                  style={{
                    backgroundColor: `${currentTableMeta.domainColor}20`,
                    color: currentTableMeta.domainColor,
                  }}
                >
                  {currentTableMeta.domainLabel}
                </span>
              </div>
            </div>

            {/* Active Foreign Key Filter Pill */}
            {activeFilter && (
              <div className="flex items-center space-x-1.5 px-2.5 py-1 rounded-full text-xs font-mono bg-cyan-950/60 border border-cyan-800/80 text-cyan-300">
                <Filter className="w-3 h-3 text-cyan-400" />
                <span>
                  {activeFilter.col} = {activeFilter.val.slice(0, 16)}...
                </span>
                <button
                  onClick={() => {
                    setActiveFilter(null);
                    setPage(1);
                  }}
                  className="hover:text-white"
                  title="Clear filter"
                >
                  <X className="w-3.5 h-3.5" />
                </button>
              </div>
            )}
          </div>

          {/* Action Tools */}
          <div className="flex items-center space-x-3">
            {/* Search Input */}
            <div className="relative w-48 md:w-60">
              <Search className="w-3.5 h-3.5 text-slate-500 absolute left-2.5 top-2.5 pointer-events-none" />
              <input
                type="text"
                value={dataSearch}
                onChange={(e) => {
                  setDataSearch(e.target.value);
                  setPage(1);
                }}
                placeholder="Search rows..."
                className="w-full bg-slate-900 border border-slate-800 focus:border-cyan-500 text-xs rounded-lg pl-8 pr-2.5 py-1.5 text-slate-200 placeholder-slate-500 focus:outline-none"
              />
            </div>

            {/* Page Size Selector */}
            <select
              value={pageSize}
              onChange={(e) => {
                setPageSize(parseInt(e.target.value, 10));
                setPage(1);
              }}
              className="bg-slate-900 border border-slate-800 text-slate-300 text-xs rounded-lg px-2 py-1.5 focus:outline-none font-mono"
            >
              <option value="10">10 / page</option>
              <option value="25">25 / page</option>
              <option value="50">50 / page</option>
              <option value="100">100 / page</option>
            </select>

            {/* Refresh Button */}
            <button
              onClick={loadData}
              className="p-1.5 rounded-lg bg-slate-900 border border-slate-800 text-slate-400 hover:text-slate-200 transition-colors"
              title="Refresh rows"
            >
              <RefreshCw className={`w-3.5 h-3.5 ${loading ? 'animate-spin text-cyan-400' : ''}`} />
            </button>
          </div>
        </div>

        {/* Spreadsheet Data Grid */}
        <div className="flex-1 overflow-auto relative">
          {loading && !tableData && (
            <div className="absolute inset-0 bg-slate-950/60 backdrop-blur-xs flex items-center justify-center z-20">
              <div className="flex items-center space-x-2 text-cyan-400 text-xs font-mono">
                <RefreshCw className="w-4 h-4 animate-spin" />
                <span>Loading database records...</span>
              </div>
            </div>
          )}

          <table className="w-full border-collapse text-left font-mono text-xs min-w-max">
            {/* Sticky Table Header */}
            <thead className="sticky top-0 z-10 bg-slate-900/95 border-b border-slate-800 backdrop-blur-md shadow-sm">
              <tr>
                <th className="p-3 w-10 text-center text-slate-500 font-semibold border-r border-slate-800/60">
                  #
                </th>
                {currentTableMeta.columns.map((col) => {
                  const isSorted = sortField === col.name;
                  return (
                    <th
                      key={col.name}
                      onClick={() => handleSort(col.name)}
                      className="p-3 font-semibold text-slate-300 hover:text-white cursor-pointer hover:bg-slate-800/40 border-r border-slate-800/60 transition-colors"
                    >
                      <div className="flex items-center justify-between space-x-2">
                        <div className="flex items-center space-x-1.5">
                          {col.isPrimaryKey && (
                            <span title="Primary Key">
                              <Key className="w-3 h-3 text-amber-400 shrink-0" />
                            </span>
                          )}
                          {col.isForeignKey && (
                            <span title="Foreign Key">
                              <LinkIcon className="w-3 h-3 text-cyan-400 shrink-0" />
                            </span>
                          )}
                          <span
                            className={
                              col.isPrimaryKey
                                ? 'text-amber-300 font-bold'
                                : col.isForeignKey
                                ? 'text-cyan-300 font-semibold'
                                : ''
                            }
                          >
                            {col.name}
                          </span>
                        </div>

                        <div className="flex items-center space-x-1 text-slate-500">
                          <span className="text-[9px] uppercase px-1 py-0.2 rounded bg-slate-950 font-normal">
                            {col.type}
                          </span>
                          {isSorted ? (
                            sortDir === 'ASC' ? (
                              <ArrowUp className="w-3 h-3 text-cyan-400" />
                            ) : (
                              <ArrowDown className="w-3 h-3 text-cyan-400" />
                            )
                          ) : (
                            <ArrowUpDown className="w-3 h-3 opacity-30" />
                          )}
                        </div>
                      </div>
                    </th>
                  );
                })}
              </tr>
            </thead>

            {/* Table Rows */}
            <tbody className="divide-y divide-slate-800/60">
              {tableData?.rows.length === 0 ? (
                <tr>
                  <td
                    colSpan={currentTableMeta.columns.length + 1}
                    className="p-12 text-center text-slate-500 italic font-sans"
                  >
                    No records found in this table matching criteria.
                  </td>
                </tr>
              ) : (
                tableData?.rows.map((row, rowIdx) => {
                  const rowNumber = (page - 1) * pageSize + rowIdx + 1;
                  const pkVal = row[currentTableMeta.primaryKey];

                  return (
                    <tr
                      key={rowIdx}
                      onClick={() => setInspectingRecordId(String(pkVal))}
                      className="hover:bg-slate-800/40 cursor-pointer transition-colors group"
                    >
                      <td className="p-3 text-center text-slate-500 border-r border-slate-800/60 font-mono text-[11px]">
                        {rowNumber}
                      </td>

                      {currentTableMeta.columns.map((col) => {
                        const val = row[col.name];
                        const isPk = col.isPrimaryKey;
                        const isFk = col.isForeignKey;
                        const fkTarget = col.foreignKeyTarget;

                        return (
                          <td
                            key={col.name}
                            className="p-3 border-r border-slate-800/60 max-w-xs truncate"
                          >
                            {val === null || val === undefined ? (
                              <span className="px-1.5 py-0.5 rounded text-[10px] bg-slate-900 text-slate-600 italic">
                                null
                              </span>
                            ) : isFk && fkTarget && typeof val === 'string' ? (
                              <button
                                onClick={(e) => {
                                  e.stopPropagation();
                                  handleNavigateForeignKey(fkTarget.table, val);
                                }}
                                className="px-1.5 py-0.5 rounded bg-cyan-950/80 border border-cyan-800/60 text-cyan-300 hover:text-cyan-100 hover:bg-cyan-900/80 flex items-center space-x-1 transition-colors text-[11px]"
                                title={`Click to navigate to ${fkTarget.table}.${fkTarget.column}`}
                              >
                                <LinkIcon className="w-2.5 h-2.5" />
                                <span className="truncate max-w-[120px]">{val}</span>
                              </button>
                            ) : isPk ? (
                              <span className="text-amber-300 font-semibold">{String(val)}</span>
                            ) : typeof val === 'boolean' ? (
                              <span
                                className={`px-1.5 py-0.5 rounded text-[10px] font-semibold ${
                                  val
                                    ? 'bg-emerald-950 text-emerald-400 border border-emerald-800'
                                    : 'bg-rose-950 text-rose-400 border border-rose-800'
                                }`}
                              >
                                {String(val)}
                              </span>
                            ) : typeof val === 'object' ? (
                              <span className="text-slate-400 text-[10px] truncate">
                                {JSON.stringify(val)}
                              </span>
                            ) : (
                              <span className="text-slate-200">{String(val)}</span>
                            )}
                          </td>
                        );
                      })}
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>

        {/* Pagination Footer */}
        <div className="h-12 border-t border-slate-800 bg-[#0b0f19] px-4 flex items-center justify-between shrink-0 font-mono text-xs">
          <div className="text-slate-400">
            Showing{' '}
            <span className="text-white font-semibold">
              {tableData ? (page - 1) * pageSize + 1 : 0}
            </span>{' '}
            to{' '}
            <span className="text-white font-semibold">
              {tableData ? Math.min(page * pageSize, tableData.totalCount) : 0}
            </span>{' '}
            of{' '}
            <span className="text-white font-semibold">
              {tableData?.totalCount.toLocaleString() ?? 0}
            </span>{' '}
            records
          </div>

          <div className="flex items-center space-x-2">
            <span className="text-slate-500 mr-2">
              Page {page} of {tableData?.totalPages || 1}
            </span>

            <button
              onClick={() => setPage(1)}
              disabled={page <= 1}
              className="p-1 rounded bg-slate-900 border border-slate-800 text-slate-400 hover:text-white disabled:opacity-30 disabled:pointer-events-none"
              title="First Page"
            >
              <ChevronsLeft className="w-4 h-4" />
            </button>
            <button
              onClick={() => setPage((p) => Math.max(1, p - 1))}
              disabled={page <= 1}
              className="p-1 rounded bg-slate-900 border border-slate-800 text-slate-400 hover:text-white disabled:opacity-30 disabled:pointer-events-none"
              title="Previous Page"
            >
              <ChevronLeft className="w-4 h-4" />
            </button>
            <button
              onClick={() => setPage((p) => Math.min(tableData?.totalPages || 1, p + 1))}
              disabled={!tableData || page >= tableData.totalPages}
              className="p-1 rounded bg-slate-900 border border-slate-800 text-slate-400 hover:text-white disabled:opacity-30 disabled:pointer-events-none"
              title="Next Page"
            >
              <ChevronRight className="w-4 h-4" />
            </button>
            <button
              onClick={() => setPage(tableData?.totalPages || 1)}
              disabled={!tableData || page >= tableData.totalPages}
              className="p-1 rounded bg-slate-900 border border-slate-800 text-slate-400 hover:text-white disabled:opacity-30 disabled:pointer-events-none"
              title="Last Page"
            >
              <ChevronsRight className="w-4 h-4" />
            </button>
          </div>
        </div>

        {/* Record Inspector Drawer */}
        {inspectingRecordId && (
          <RecordInspector
            tableName={currentTableMeta.tableName}
            recordId={inspectingRecordId}
            schema={schema}
            onClose={() => setInspectingRecordId(null)}
            onNavigateToRecord={(tgtTable, tgtId) => {
              handleNavigateForeignKey(tgtTable, tgtId);
              setInspectingRecordId(tgtId);
            }}
          />
        )}
      </main>
    </div>
  );
};
