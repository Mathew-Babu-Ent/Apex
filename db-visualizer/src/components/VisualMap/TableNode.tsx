import React from 'react';
import { Key, Link, ExternalLink, ChevronRight, Layers } from 'lucide-react';
import { TableMeta, NodePosition } from '../../types/visualizer';

interface TableNodeProps {
  table: TableMeta;
  position: NodePosition;
  isSelected: boolean;
  isNeighbor: boolean;
  isDimmed: boolean;
  isJourneyActive: boolean;
  onSelect: (tableName: string) => void;
  onOpenExplorer: (tableName: string) => void;
  onStartDrag: (tableName: string, e: React.MouseEvent) => void;
  justUpdated?: boolean;
}

export const TableNode: React.FC<TableNodeProps> = ({
  table,
  position,
  isSelected,
  isNeighbor,
  isDimmed,
  isJourneyActive,
  onSelect,
  onOpenExplorer,
  onStartDrag,
  justUpdated,
}) => {
  // Sort columns: Primary Keys first, then Foreign Keys, then others
  const topColumns = React.useMemo(() => {
    const pks = table.columns.filter((c) => c.isPrimaryKey);
    const fks = table.columns.filter((c) => c.isForeignKey && !c.isPrimaryKey);
    const others = table.columns.filter((c) => !c.isPrimaryKey && !c.isForeignKey);
    return [...pks, ...fks, ...others].slice(0, 4);
  }, [table.columns]);

  return (
    <div
      style={{
        transform: `translate(${position.x}px, ${position.y}px)`,
        width: 270,
      }}
      className={`absolute select-none rounded-xl transition-opacity duration-200 border cursor-grab active:cursor-grabbing backdrop-blur-md shadow-xl ${
        isDimmed ? 'opacity-20 pointer-events-none' : 'opacity-100'
      } ${
        isJourneyActive
          ? 'animate-journey-glow z-30 bg-slate-900/95 ring-2 ring-amber-400'
          : isSelected
          ? 'border-cyan-400 ring-2 ring-cyan-500/50 bg-slate-900/95 z-20 shadow-cyan-500/20 shadow-2xl'
          : isNeighbor
          ? 'border-cyan-700/80 bg-slate-900/90 z-10'
          : 'border-slate-800/80 bg-slate-900/80 hover:border-slate-700 z-0'
      }`}
      onMouseDown={(e) => {
        // Prevent drag on button click
        if ((e.target as HTMLElement).closest('button')) return;
        onStartDrag(table.tableName, e);
      }}
      onClick={(e) => {
        e.stopPropagation();
        onSelect(table.tableName);
      }}
    >
      {/* Top Domain Color Accent Bar */}
      <div
        className="h-1.5 w-full rounded-t-xl"
        style={{ backgroundColor: table.domainColor }}
      />

      {/* Node Header */}
      <div className="p-3 pb-2 border-b border-slate-800/60">
        <div className="flex items-start justify-between">
          <div>
            <span
              className="text-[10px] font-semibold tracking-wider uppercase px-1.5 py-0.5 rounded-md font-mono"
              style={{
                backgroundColor: `${table.domainColor}20`,
                color: table.domainColor,
              }}
            >
              {table.domainLabel}
            </span>
            <h3 className="font-bold text-sm text-slate-100 mt-1 leading-tight group-hover:text-cyan-400">
              {table.friendlyName}
            </h3>
            <span className="font-mono text-[11px] text-slate-400">{table.tableName}</span>
          </div>

          {/* Live Record Count Pill */}
          <div
            className={`flex items-center space-x-1 px-2 py-0.5 rounded-full text-xs font-mono font-semibold transition-all ${
              justUpdated
                ? 'bg-emerald-500 text-slate-950 scale-110 shadow-lg shadow-emerald-500/50'
                : 'bg-slate-800 text-slate-300 border border-slate-700/60'
            }`}
            title="Total records currently in database"
          >
            <span>{table.rowCount.toLocaleString()}</span>
          </div>
        </div>

        {/* Short description */}
        <p className="text-[11px] text-slate-400 mt-2 line-clamp-2 leading-relaxed">
          {table.description}
        </p>
      </div>

      {/* Top Columns Preview */}
      <div className="p-3 py-2 space-y-1 bg-slate-950/40">
        <div className="text-[10px] font-mono text-slate-500 uppercase tracking-wider flex items-center justify-between">
          <span>Columns ({table.columns.length})</span>
          <span>Type</span>
        </div>

        {topColumns.map((col) => (
          <div
            key={col.name}
            className="flex items-center justify-between text-xs font-mono py-0.5"
          >
            <div className="flex items-center space-x-1.5 truncate pr-2">
              {col.isPrimaryKey && (
                <span title="Primary Key (Unique ID)">
                  <Key className="w-3 h-3 text-amber-400 shrink-0" />
                </span>
              )}
              {col.isForeignKey && (
                <span title="Foreign Key (Link to another table)">
                  <Link className="w-3 h-3 text-cyan-400 shrink-0" />
                </span>
              )}
              {!col.isPrimaryKey && !col.isForeignKey && (
                <span className="w-1.5 h-1.5 rounded-full bg-slate-600 shrink-0 ml-0.5 mr-1" />
              )}
              <span
                className={`truncate ${
                  col.isPrimaryKey
                    ? 'text-amber-300 font-semibold'
                    : col.isForeignKey
                    ? 'text-cyan-300 font-medium'
                    : 'text-slate-300'
                }`}
              >
                {col.name}
              </span>
            </div>
            <span className="text-[10px] text-slate-500 shrink-0 uppercase">
              {col.type}
            </span>
          </div>
        ))}

        {table.columns.length > 4 && (
          <div className="text-[10px] text-slate-500 text-center pt-0.5 italic">
            + {table.columns.length - 4} more columns
          </div>
        )}
      </div>

      {/* Node Footer Actions */}
      <div className="p-2 border-t border-slate-800/60 flex items-center justify-between bg-slate-950/20 text-xs">
        <span className="text-[10px] text-slate-400 flex items-center space-x-1">
          <Layers className="w-3 h-3 text-slate-500" />
          <span>{table.foreignKeys.length} links</span>
        </span>

        <button
          onClick={(e) => {
            e.stopPropagation();
            onOpenExplorer(table.tableName);
          }}
          className="flex items-center space-x-1 text-[11px] text-cyan-400 hover:text-cyan-300 px-2 py-1 rounded hover:bg-cyan-950/40 font-medium transition-colors"
        >
          <span>Explore Data</span>
          <ExternalLink className="w-3 h-3" />
        </button>
      </div>
    </div>
  );
};
