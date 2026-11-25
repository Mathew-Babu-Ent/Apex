import React, { useEffect, useState } from 'react';
import {
  X,
  Key,
  Link as LinkIcon,
  ExternalLink,
  HelpCircle,
  ChevronDown,
  ChevronUp,
  Layers,
  Database,
  ArrowRight,
  Sparkles,
} from 'lucide-react';
import { TableMeta, SchemaGraph } from '../../types/visualizer';
import { fetchTableData } from '../../services/api';

interface TableInfoDrawerProps {
  tableName: string | null;
  schema: SchemaGraph;
  onClose: () => void;
  onSelectTable: (name: string) => void;
  onOpenExplorer: (name: string) => void;
}

export const TableInfoDrawer: React.FC<TableInfoDrawerProps> = ({
  tableName,
  schema,
  onClose,
  onSelectTable,
  onOpenExplorer,
}) => {
  const [showGlossary, setShowGlossary] = useState(false);
  const [exampleRows, setExampleRows] = useState<Record<string, any>[]>([]);
  const [loadingExamples, setLoadingExamples] = useState(false);

  const table = React.useMemo(() => {
    if (!tableName) return null;
    return schema.tables.find((t) => t.tableName === tableName) || null;
  }, [tableName, schema]);

  // Incoming and outgoing relationships
  const relationships = React.useMemo(() => {
    if (!tableName) return { outgoing: [], incoming: [] };
    const outgoing = schema.relationships.filter((r) => r.fromTable === tableName);
    const incoming = schema.relationships.filter((r) => r.toTable === tableName);
    return { outgoing, incoming };
  }, [tableName, schema]);

  // Load sample live rows
  useEffect(() => {
    if (!tableName) return;
    setLoadingExamples(true);
    fetchTableData(tableName, { pageSize: 3 })
      .then((data) => setExampleRows(data.rows))
      .catch(() => setExampleRows([]))
      .finally(() => setLoadingExamples(false));
  }, [tableName]);

  if (!table) return null;

  return (
    <aside className="absolute top-14 right-0 bottom-0 w-full sm:w-96 md:w-[450px] bg-slate-900/95 border-l border-slate-800 backdrop-blur-xl shadow-2xl z-30 flex flex-col overflow-hidden animate-in slide-in-from-right duration-200">
      {/* Drawer Header */}
      <div className="p-4 border-b border-slate-800 flex items-start justify-between bg-slate-950/60">
        <div>
          <div className="flex items-center space-x-2">
            <span
              className="text-[10px] font-semibold tracking-wider uppercase px-2 py-0.5 rounded-md font-mono"
              style={{
                backgroundColor: `${table.domainColor}20`,
                color: table.domainColor,
              }}
            >
              {table.domainLabel}
            </span>
            <span className="text-xs font-mono text-slate-400">
              {table.rowCount.toLocaleString()} rows
            </span>
          </div>
          <h2 className="text-lg font-bold text-white mt-1">{table.friendlyName}</h2>
          <span className="font-mono text-xs text-slate-400">{table.tableName}</span>
        </div>

        <div className="flex items-center space-x-1">
          <button
            onClick={() => onOpenExplorer(table.tableName)}
            className="p-1.5 rounded-lg text-cyan-400 hover:text-cyan-300 hover:bg-slate-800 transition-colors"
            title="Open in Table Explorer"
          >
            <ExternalLink className="w-4 h-4" />
          </button>
          <button
            onClick={onClose}
            className="p-1.5 rounded-lg text-slate-400 hover:text-slate-200 hover:bg-slate-800 transition-colors"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
      </div>

      {/* Drawer Content */}
      <div className="flex-1 overflow-y-auto p-4 space-y-5">
        {/* Simple Explanation (3rd Grader Friendly) */}
        <section className="bg-slate-950/40 border border-slate-800/80 rounded-xl p-3.5">
          <div className="flex items-center space-x-1.5 text-xs font-semibold text-cyan-400 mb-1.5">
            <Sparkles className="w-3.5 h-3.5" />
            <span>What this table does in plain English</span>
          </div>
          <p className="text-sm text-slate-200 leading-relaxed font-sans">{table.description}</p>
          <div className="mt-3 pt-2.5 border-t border-slate-800/60">
            <span className="text-[11px] font-medium text-slate-400 block mb-0.5">Why Apex needs this:</span>
            <p className="text-xs text-slate-300 leading-relaxed">{table.purpose}</p>
          </div>
        </section>

        {/* Database Beginner Glossary Accordion */}
        <div className="border border-slate-800 rounded-xl overflow-hidden bg-slate-950/20">
          <button
            onClick={() => setShowGlossary(!showGlossary)}
            className="w-full px-3 py-2.5 flex items-center justify-between text-xs font-medium text-slate-300 hover:text-white transition-colors"
          >
            <div className="flex items-center space-x-2">
              <HelpCircle className="w-3.5 h-3.5 text-amber-400" />
              <span>Database Terms Explained for Beginners</span>
            </div>
            {showGlossary ? <ChevronUp className="w-3.5 h-3.5" /> : <ChevronDown className="w-3.5 h-3.5" />}
          </button>

          {showGlossary && (
            <div className="p-3 pt-0 text-xs space-y-2 text-slate-300 border-t border-slate-800/60 bg-slate-900/60">
              <div className="mt-2">
                <span className="text-amber-400 font-semibold font-mono">🔑 Primary Key:</span>
                <p className="text-slate-400 text-[11px]">The unique ID that identifies one specific record so it can never be confused with another.</p>
              </div>
              <div>
                <span className="text-cyan-400 font-semibold font-mono">🔗 Foreign Key:</span>
                <p className="text-slate-400 text-[11px]">A link that connects a record in this table to another table (e.g. sale_id connects an item to a sale).</p>
              </div>
              <div>
                <span className="text-emerald-400 font-semibold font-mono">📊 Table:</span>
                <p className="text-slate-400 text-[11px]">Think of it as a spreadsheet storing one specific kind of information (like Sales or Products).</p>
              </div>
              <div>
                <span className="text-violet-400 font-semibold font-mono">📄 Row:</span>
                <p className="text-slate-400 text-[11px]">One single individual record (e.g. one sale receipt or one customer).</p>
              </div>
            </div>
          )}
        </div>

        {/* Connected Tables (Relationships) */}
        <section className="space-y-2">
          <h4 className="text-xs font-bold text-slate-400 uppercase tracking-wider font-mono flex items-center space-x-1.5">
            <Layers className="w-3.5 h-3.5" />
            <span>Connected Tables</span>
          </h4>

          {relationships.outgoing.length === 0 && relationships.incoming.length === 0 && (
            <div className="text-xs text-slate-500 italic">No direct connections.</div>
          )}

          {/* Outgoing (This table points to) */}
          {relationships.outgoing.map((rel) => {
            const targetTable = schema.tables.find((t) => t.tableName === rel.toTable);
            return (
              <div
                key={rel.id}
                className="bg-slate-950/40 border border-slate-800 rounded-lg p-2.5 text-xs hover:border-cyan-500/50 transition-colors"
              >
                <div className="flex items-center justify-between">
                  <div className="flex items-center space-x-1.5">
                    <span className="text-cyan-400 font-mono font-medium">Links to:</span>
                    <button
                      onClick={() => onSelectTable(rel.toTable)}
                      className="text-slate-200 font-semibold hover:text-cyan-300 underline underline-offset-2 flex items-center space-x-1"
                    >
                      <span>{targetTable?.friendlyName || rel.toTable}</span>
                      <ArrowRight className="w-3 h-3 text-cyan-500" />
                    </button>
                  </div>
                  <span className="text-[10px] font-mono px-1.5 py-0.5 rounded bg-slate-800 text-slate-400">
                    via {rel.fromColumn}
                  </span>
                </div>
                <p className="text-[11px] text-slate-400 mt-1.5 leading-relaxed">
                  {rel.explanation}
                </p>
              </div>
            );
          })}

          {/* Incoming (Other tables point to this) */}
          {relationships.incoming.map((rel) => {
            const sourceTable = schema.tables.find((t) => t.tableName === rel.fromTable);
            return (
              <div
                key={rel.id}
                className="bg-slate-950/40 border border-slate-800 rounded-lg p-2.5 text-xs hover:border-emerald-500/50 transition-colors"
              >
                <div className="flex items-center justify-between">
                  <div className="flex items-center space-x-1.5">
                    <span className="text-emerald-400 font-mono font-medium">Referenced by:</span>
                    <button
                      onClick={() => onSelectTable(rel.fromTable)}
                      className="text-slate-200 font-semibold hover:text-emerald-300 underline underline-offset-2 flex items-center space-x-1"
                    >
                      <span>{sourceTable?.friendlyName || rel.fromTable}</span>
                      <ArrowRight className="w-3 h-3 text-emerald-500" />
                    </button>
                  </div>
                  <span className="text-[10px] font-mono px-1.5 py-0.5 rounded bg-slate-800 text-slate-400">
                    via {rel.fromColumn}
                  </span>
                </div>
                <p className="text-[11px] text-slate-400 mt-1.5 leading-relaxed">
                  {rel.explanation}
                </p>
              </div>
            );
          })}
        </section>

        {/* Columns Detail */}
        <section className="space-y-2">
          <h4 className="text-xs font-bold text-slate-400 uppercase tracking-wider font-mono">
            Columns ({table.columns.length})
          </h4>

          <div className="space-y-1.5">
            {table.columns.map((col) => (
              <div
                key={col.name}
                className="bg-slate-950/40 border border-slate-800/80 rounded-lg p-2 text-xs"
              >
                <div className="flex items-center justify-between font-mono">
                  <div className="flex items-center space-x-1.5 truncate">
                    {col.isPrimaryKey && <Key className="w-3 h-3 text-amber-400 shrink-0" />}
                    {col.isForeignKey && <LinkIcon className="w-3 h-3 text-cyan-400 shrink-0" />}
                    <span
                      className={`font-semibold ${
                        col.isPrimaryKey
                          ? 'text-amber-300'
                          : col.isForeignKey
                          ? 'text-cyan-300'
                          : 'text-slate-200'
                      }`}
                    >
                      {col.name}
                    </span>
                  </div>
                  <span className="text-[10px] uppercase text-slate-500 px-1 py-0.5 rounded bg-slate-900">
                    {col.type}
                  </span>
                </div>
                <p className="text-[11px] text-slate-400 mt-1 leading-relaxed">
                  {col.description}
                </p>
                {col.foreignKeyTarget && (
                  <div className="mt-1 text-[10px] font-mono text-cyan-400">
                    🔗 Links to{' '}
                    <button
                      onClick={() => onSelectTable(col.foreignKeyTarget!.table)}
                      className="underline hover:text-cyan-300"
                    >
                      {col.foreignKeyTarget.table}.{col.foreignKeyTarget.column}
                    </button>
                  </div>
                )}
              </div>
            ))}
          </div>
        </section>

        {/* Live Example Records Preview */}
        <section className="space-y-2 pb-6">
          <div className="flex items-center justify-between">
            <h4 className="text-xs font-bold text-slate-400 uppercase tracking-wider font-mono">
              Live Records Preview
            </h4>
            <span className="text-[10px] text-slate-500 font-mono">Masked for Security</span>
          </div>

          {loadingExamples ? (
            <div className="text-xs text-slate-500 py-3 text-center">Loading live records...</div>
          ) : exampleRows.length === 0 ? (
            <div className="text-xs text-slate-500 py-3 text-center italic bg-slate-950/20 rounded-lg border border-slate-800">
              No records currently in this table.
            </div>
          ) : (
            <div className="space-y-2">
              {exampleRows.map((row, idx) => (
                <div
                  key={idx}
                  className="bg-slate-950/60 border border-slate-800 rounded-lg p-2.5 font-mono text-[11px] space-y-1 overflow-x-auto"
                >
                  {Object.entries(row)
                    .slice(0, 5)
                    .map(([k, v]) => (
                      <div key={k} className="flex items-start justify-between">
                        <span className="text-slate-400 shrink-0 pr-2">{k}:</span>
                        <span className="text-slate-200 truncate">
                          {v === null ? (
                            <span className="text-slate-600 italic">null</span>
                          ) : typeof v === 'object' ? (
                            JSON.stringify(v)
                          ) : (
                            String(v)
                          )}
                        </span>
                      </div>
                    ))}
                </div>
              ))}
            </div>
          )}
        </section>
      </div>

      {/* Drawer Footer Button */}
      <div className="p-3 border-t border-slate-800 bg-slate-950/80">
        <button
          onClick={() => onOpenExplorer(table.tableName)}
          className="w-full py-2 px-3 rounded-lg bg-cyan-600 hover:bg-cyan-500 text-white font-medium text-xs flex items-center justify-center space-x-2 shadow-lg shadow-cyan-600/20 transition-colors"
        >
          <Database className="w-3.5 h-3.5" />
          <span>Open Full Table Explorer ({table.rowCount} rows)</span>
        </button>
      </div>
    </aside>
  );
};
