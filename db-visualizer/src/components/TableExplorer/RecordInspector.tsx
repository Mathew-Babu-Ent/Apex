import React, { useEffect, useState } from 'react';
import { X, Copy, Check, Key, Link as LinkIcon, Database, ArrowRight } from 'lucide-react';
import { fetchRecordDetail } from '../../services/api';
import { SchemaGraph } from '../../types/visualizer';

interface RecordInspectorProps {
  tableName: string;
  recordId: string;
  schema: SchemaGraph;
  onClose: () => void;
  onNavigateToRecord: (targetTable: string, targetId: string) => void;
}

export const RecordInspector: React.FC<RecordInspectorProps> = ({
  tableName,
  recordId,
  schema,
  onClose,
  onNavigateToRecord,
}) => {
  const [detail, setDetail] = useState<{
    tableName: string;
    record: Record<string, any>;
    related: Record<string, any[]>;
  } | null>(null);
  const [loading, setLoading] = useState(true);
  const [copied, setCopied] = useState(false);

  const tableMeta = schema.tables.find((t) => t.tableName === tableName);

  useEffect(() => {
    setLoading(true);
    fetchRecordDetail(tableName, recordId)
      .then((data) => setDetail(data))
      .catch((err) => console.error('Failed to load record details:', err))
      .finally(() => setLoading(false));
  }, [tableName, recordId]);

  const copyAsJson = () => {
    if (!detail) return;
    navigator.clipboard.writeText(JSON.stringify(detail.record, null, 2));
    setCopied(true);
    setTimeout(() => setCopied(false), 2000);
  };

  return (
    <aside className="absolute top-0 right-0 bottom-0 w-full sm:w-[480px] bg-slate-900/98 border-l border-slate-800 backdrop-blur-2xl shadow-2xl z-40 flex flex-col overflow-hidden animate-in slide-in-from-right duration-200">
      {/* Header */}
      <div className="p-4 border-b border-slate-800 flex items-center justify-between bg-slate-950/70">
        <div>
          <div className="flex items-center space-x-2">
            <span className="text-[10px] uppercase font-mono px-1.5 py-0.5 rounded bg-slate-800 text-slate-300">
              Record Inspector
            </span>
            <span className="text-xs font-mono text-cyan-400">{tableName}</span>
          </div>
          <h3 className="text-sm font-bold text-white mt-1 truncate max-w-xs">
            {tableMeta?.friendlyName || tableName}
          </h3>
        </div>

        <div className="flex items-center space-x-1">
          <button
            onClick={copyAsJson}
            className="p-1.5 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800 transition-colors flex items-center space-x-1 text-xs"
            title="Copy as JSON"
          >
            {copied ? <Check className="w-4 h-4 text-emerald-400" /> : <Copy className="w-4 h-4" />}
          </button>
          <button
            onClick={onClose}
            className="p-1.5 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800 transition-colors"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
      </div>

      {/* Body */}
      <div className="flex-1 overflow-y-auto p-4 space-y-5">
        {loading ? (
          <div className="py-12 text-center text-xs text-slate-500 font-mono">
            Loading record details...
          </div>
        ) : !detail ? (
          <div className="py-12 text-center text-xs text-rose-400 font-mono">
            Could not load record.
          </div>
        ) : (
          <>
            {/* Fields List */}
            <section className="space-y-2">
              <h4 className="text-xs font-bold text-slate-400 uppercase tracking-wider font-mono">
                Fields & Values
              </h4>

              <div className="space-y-1.5">
                {Object.entries(detail.record).map(([colName, val]) => {
                  const colMeta = tableMeta?.columns.find((c) => c.name === colName);
                  const isPk = colMeta?.isPrimaryKey;
                  const isFk = colMeta?.isForeignKey;
                  const fkTarget = colMeta?.foreignKeyTarget;

                  return (
                    <div
                      key={colName}
                      className="bg-slate-950/40 border border-slate-800/80 rounded-lg p-2 text-xs"
                    >
                      <div className="flex items-center justify-between font-mono text-[11px] mb-1">
                        <div className="flex items-center space-x-1 text-slate-400">
                          {isPk && <Key className="w-3 h-3 text-amber-400" />}
                          {isFk && <LinkIcon className="w-3 h-3 text-cyan-400" />}
                          <span
                            className={
                              isPk
                                ? 'text-amber-300 font-semibold'
                                : isFk
                                ? 'text-cyan-300 font-semibold'
                                : 'text-slate-300'
                            }
                          >
                            {colName}
                          </span>
                        </div>
                        <span className="text-[10px] text-slate-500 uppercase">
                          {colMeta?.type || typeof val}
                        </span>
                      </div>

                      {/* Value rendering */}
                      <div className="font-mono text-xs break-all">
                        {val === null ? (
                          <span className="px-1.5 py-0.5 rounded text-[10px] bg-slate-800/80 text-slate-500 italic">
                            null
                          </span>
                        ) : isFk && fkTarget && typeof val === 'string' ? (
                          <div className="flex items-center space-x-2">
                            <span className="text-cyan-300">{val}</span>
                            <button
                              onClick={() => onNavigateToRecord(fkTarget.table, val)}
                              className="px-2 py-0.5 rounded bg-cyan-950/80 border border-cyan-800/60 text-cyan-400 hover:text-cyan-200 text-[10px] flex items-center space-x-1 shrink-0"
                            >
                              <span>View {fkTarget.table}</span>
                              <ArrowRight className="w-3 h-3" />
                            </button>
                          </div>
                        ) : typeof val === 'object' ? (
                          <pre className="p-2 rounded bg-slate-950 text-[10px] text-slate-300 overflow-x-auto border border-slate-800">
                            {JSON.stringify(val, null, 2)}
                          </pre>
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
                        ) : (
                          <span className="text-slate-200">{String(val)}</span>
                        )}
                      </div>
                    </div>
                  );
                })}
              </div>
            </section>

            {/* Related Records Sections */}
            {Object.keys(detail.related).length > 0 && (
              <section className="space-y-3 pt-2">
                <h4 className="text-xs font-bold text-slate-400 uppercase tracking-wider font-mono">
                  Related Child Records
                </h4>

                {Object.entries(detail.related).map(([childTable, childRows]) => {
                  const childMeta = schema.tables.find((t) => t.tableName === childTable);
                  return (
                    <div
                      key={childTable}
                      className="border border-slate-800 rounded-xl overflow-hidden bg-slate-950/40"
                    >
                      <div className="p-2.5 bg-slate-950/70 border-b border-slate-800 flex items-center justify-between">
                        <div className="flex items-center space-x-2">
                          <Database className="w-3.5 h-3.5 text-cyan-400" />
                          <span className="text-xs font-semibold text-white">
                            {childMeta?.friendlyName || childTable}
                          </span>
                        </div>
                        <span className="text-[10px] font-mono px-1.5 py-0.5 rounded bg-slate-800 text-slate-300">
                          {childRows.length} items
                        </span>
                      </div>

                      <div className="divide-y divide-slate-800/60 p-2 space-y-1.5">
                        {childRows.map((crow, idx) => (
                          <div
                            key={idx}
                            onClick={() => onNavigateToRecord(childTable, crow.id)}
                            className="p-2 rounded bg-slate-900/60 hover:bg-slate-800/80 cursor-pointer font-mono text-[11px] space-y-1 transition-colors"
                          >
                            <div className="flex items-center justify-between text-cyan-300">
                              <span>ID: {crow.id?.slice(0, 13)}...</span>
                              <span className="text-[10px] text-slate-500 flex items-center space-x-0.5">
                                <span>Inspect</span>
                                <ArrowRight className="w-3 h-3" />
                              </span>
                            </div>
                            <div className="text-slate-400 text-[10px] truncate">
                              {Object.entries(crow)
                                .filter(([k]) => !['id', 'created_at', 'updated_at'].includes(k))
                                .slice(0, 3)
                                .map(([k, v]) => `${k}: ${v}`)
                                .join(' • ')}
                            </div>
                          </div>
                        ))}
                      </div>
                    </div>
                  );
                })}
              </section>
            )}
          </>
        )}
      </div>
    </aside>
  );
};
