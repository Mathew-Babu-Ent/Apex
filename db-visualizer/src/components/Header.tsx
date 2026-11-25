import React from 'react';
import { Database, Map, Table, GraduationCap, RefreshCw, Search, ShieldCheck } from 'lucide-react';
import { ConnectionStatus, SchemaGraph, TableMeta } from '../types/visualizer';

interface HeaderProps {
  activeView: 'map' | 'explorer';
  setActiveView: (view: 'map' | 'explorer') => void;
  learningMode: boolean;
  setLearningMode: (val: boolean) => void;
  connectionStatus: ConnectionStatus;
  schema: SchemaGraph | null;
  onRefresh: () => void;
  searchQuery: string;
  setSearchQuery: (q: string) => void;
  onSelectTable: (tableName: string) => void;
}

export const Header: React.FC<HeaderProps> = ({
  activeView,
  setActiveView,
  learningMode,
  setLearningMode,
  connectionStatus,
  schema,
  onRefresh,
  searchQuery,
  setSearchQuery,
  onSelectTable,
}) => {
  const [isSearchOpen, setIsSearchOpen] = React.useState(false);

  const filteredTables = React.useMemo(() => {
    if (!schema || !searchQuery.trim()) return [];
    const q = searchQuery.toLowerCase();
    return schema.tables.filter(
      (t) =>
        t.tableName.toLowerCase().includes(q) ||
        t.friendlyName.toLowerCase().includes(q) ||
        t.domainLabel.toLowerCase().includes(q)
    );
  }, [schema, searchQuery]);

  return (
    <header className="h-14 border-b border-slate-800 bg-[#0b0f19] px-4 flex items-center justify-between z-30 select-none">
      {/* Left: Brand & DB Info */}
      <div className="flex items-center space-x-3">
        <div className="flex items-center space-x-2">
          <div className="w-8 h-8 rounded-lg bg-gradient-to-tr from-cyan-600 to-emerald-500 flex items-center justify-center shadow-lg shadow-cyan-500/20">
            <Database className="w-4 h-4 text-white" />
          </div>
          <div>
            <div className="flex items-center space-x-2">
              <span className="font-bold text-sm tracking-wide text-white">APEX</span>
              <span className="text-xs px-1.5 py-0.5 rounded bg-cyan-950/80 text-cyan-400 border border-cyan-800/50 font-mono font-medium">
                DB VISUALIZER
              </span>
            </div>
          </div>
        </div>

        {/* Live DB Status Badge */}
        <div className="hidden md:flex items-center space-x-2 pl-3 border-l border-slate-800">
          <div className="flex items-center space-x-1.5 px-2 py-1 rounded-full text-xs font-mono bg-slate-900 border border-slate-800">
            {connectionStatus === 'connected' && (
              <>
                <span className="w-2 h-2 rounded-full bg-emerald-500 animate-pulse"></span>
                <span className="text-emerald-400 font-medium">Live Neon Postgres</span>
              </>
            )}
            {connectionStatus === 'reconnecting' && (
              <>
                <span className="w-2 h-2 rounded-full bg-amber-500 animate-ping"></span>
                <span className="text-amber-400 font-medium">Reconnecting...</span>
              </>
            )}
            {connectionStatus === 'offline' && (
              <>
                <span className="w-2 h-2 rounded-full bg-rose-500"></span>
                <span className="text-rose-400 font-medium">Offline</span>
              </>
            )}
          </div>

          {schema && (
            <div className="hidden lg:flex items-center space-x-2 text-xs text-slate-400 font-mono">
              <span className="text-slate-300 font-semibold">{schema.totalTables}</span> tables
              <span className="text-slate-600">•</span>
              <span className="text-emerald-400 font-semibold">{schema.totalRecords.toLocaleString()}</span> records
              <span className="text-slate-600">•</span>
              <span className="text-cyan-400 font-semibold">{schema.relationships.length}</span> relations
            </div>
          )}
        </div>
      </div>

      {/* Center: Search & Table Jump */}
      <div className="relative w-64 md:w-80">
        <div className="relative flex items-center">
          <Search className="w-3.5 h-3.5 text-slate-400 absolute left-3 pointer-events-none" />
          <input
            type="text"
            value={searchQuery}
            onChange={(e) => {
              setSearchQuery(e.target.value);
              setIsSearchOpen(true);
            }}
            onFocus={() => setIsSearchOpen(true)}
            placeholder="Search table or domain..."
            className="w-full bg-slate-900/90 border border-slate-800 focus:border-cyan-500 text-xs rounded-lg pl-8 pr-3 py-1.5 text-slate-200 placeholder-slate-500 focus:outline-none transition-colors"
          />
        </div>

        {/* Search Results Dropdown */}
        {isSearchOpen && filteredTables.length > 0 && (
          <div className="absolute top-full left-0 right-0 mt-1 bg-slate-900 border border-slate-700 rounded-lg shadow-2xl py-1 max-h-60 overflow-y-auto z-50">
            {filteredTables.map((t) => (
              <button
                key={t.tableName}
                onClick={() => {
                  onSelectTable(t.tableName);
                  setIsSearchOpen(false);
                  setSearchQuery('');
                }}
                className="w-full px-3 py-2 text-left hover:bg-slate-800 flex items-center justify-between text-xs transition-colors group"
              >
                <div>
                  <div className="font-medium text-slate-200 group-hover:text-cyan-300">
                    {t.friendlyName}
                  </div>
                  <div className="font-mono text-[10px] text-slate-500">{t.tableName}</div>
                </div>
                <div className="flex items-center space-x-2">
                  <span
                    className="text-[10px] px-1.5 py-0.5 rounded font-mono"
                    style={{ backgroundColor: `${t.domainColor}20`, color: t.domainColor }}
                  >
                    {t.rowCount} rows
                  </span>
                </div>
              </button>
            ))}
          </div>
        )}
      </div>

      {/* Right: Controls & View Switcher */}
      <div className="flex items-center space-x-2">
        {/* Learning Mode Toggle */}
        <button
          onClick={() => setLearningMode(!learningMode)}
          className={`flex items-center space-x-1.5 px-3 py-1.5 rounded-lg text-xs font-medium transition-all ${
            learningMode
              ? 'bg-gradient-to-r from-amber-500/20 to-orange-500/20 border border-amber-500/40 text-amber-300 shadow-lg shadow-amber-500/10'
              : 'bg-slate-900 border border-slate-800 text-slate-400 hover:text-slate-200 hover:border-slate-700'
          }`}
          title="Turn on beginner-friendly explanations and guided walkthroughs of Apex transactions"
        >
          <GraduationCap className={`w-3.5 h-3.5 ${learningMode ? 'text-amber-400 animate-bounce' : ''}`} />
          <span>Learning Mode</span>
          <span
            className={`text-[9px] px-1 py-0.2 rounded font-mono uppercase font-bold ${
              learningMode ? 'bg-amber-400 text-slate-950' : 'bg-slate-800 text-slate-400'
            }`}
          >
            {learningMode ? 'ON' : 'OFF'}
          </span>
        </button>

        {/* View Switcher: Map vs Table Explorer */}
        <div className="flex items-center bg-slate-900 border border-slate-800 rounded-lg p-0.5">
          <button
            onClick={() => setActiveView('map')}
            className={`flex items-center space-x-1 px-3 py-1 rounded-md text-xs font-medium transition-colors ${
              activeView === 'map'
                ? 'bg-slate-800 text-cyan-400 shadow-sm'
                : 'text-slate-400 hover:text-slate-200'
            }`}
          >
            <Map className="w-3.5 h-3.5" />
            <span className="hidden sm:inline">Graph Map</span>
          </button>
          <button
            onClick={() => setActiveView('explorer')}
            className={`flex items-center space-x-1 px-3 py-1 rounded-md text-xs font-medium transition-colors ${
              activeView === 'explorer'
                ? 'bg-slate-800 text-cyan-400 shadow-sm'
                : 'text-slate-400 hover:text-slate-200'
            }`}
          >
            <Table className="w-3.5 h-3.5" />
            <span className="hidden sm:inline">Table Explorer</span>
          </button>
        </div>

        {/* Refresh Button */}
        <button
          onClick={onRefresh}
          className="p-1.5 rounded-lg bg-slate-900 border border-slate-800 text-slate-400 hover:text-slate-200 hover:border-slate-700 transition-colors"
          title="Refresh database schema and row counts"
        >
          <RefreshCw className="w-3.5 h-3.5" />
        </button>
      </div>
    </header>
  );
};
