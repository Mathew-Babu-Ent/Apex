import React, { useState, useEffect } from 'react';
import { useLiveDatabase } from './hooks/useLiveDatabase';
import { useGraphLayout } from './hooks/useGraphLayout';
import { fetchJourneys } from './services/api';
import { LearningJourney } from './types/visualizer';
import { Header } from './components/Header';
import { MapCanvas } from './components/VisualMap/MapCanvas';
import { TableInfoDrawer } from './components/InfoPanel/TableInfoDrawer';
import { TableExplorer } from './components/TableExplorer/TableExplorer';
import { JourneyWalkthrough } from './components/LearningMode/JourneyWalkthrough';
import { Database, AlertTriangle, RefreshCw } from 'lucide-react';

export function App() {
  const {
    schema,
    loading,
    error,
    connectionStatus,
    recentChanges,
    refreshAll,
  } = useLiveDatabase();

  const [journeys, setJourneys] = useState<LearningJourney[]>([]);
  const [activeView, setActiveView] = useState<'map' | 'explorer'>('map');
  const [learningMode, setLearningMode] = useState(false);
  const [selectedTable, setSelectedTable] = useState<string | null>(null);
  const [explorerTable, setExplorerTable] = useState<string>('sales');
  const [explorerFilter, setExplorerFilter] = useState<{ col: string; val: string } | null>(null);
  const [searchQuery, setSearchQuery] = useState('');

  // Learning journey state
  const [activeJourneyId, setActiveJourneyId] = useState<string>('pos-sale-journey');
  const [currentStepIndex, setCurrentStepIndex] = useState<number>(0);

  // Graph Layout
  const {
    positions,
    updateNodePosition,
    resetLayout,
    autoArrangeForce,
  } = useGraphLayout(schema?.tables || [], schema?.relationships || []);

  // Load journeys on mount
  useEffect(() => {
    fetchJourneys()
      .then((j) => setJourneys(j))
      .catch((err) => console.error('Failed to load journeys:', err));
  }, []);

  // When opening Table Explorer from node or drawer
  const handleOpenExplorer = (tableName: string) => {
    setExplorerTable(tableName);
    setActiveView('explorer');
    setSelectedTable(null);
  };

  // Learning Mode active table calculation
  const journeyActiveTable = React.useMemo(() => {
    if (!learningMode || journeys.length === 0) return null;
    const j = journeys.find((item) => item.id === activeJourneyId) || journeys[0];
    return j?.steps[currentStepIndex]?.table || null;
  }, [learningMode, journeys, activeJourneyId, currentStepIndex]);

  if (loading && !schema) {
    return (
      <div className="w-screen h-screen bg-[#090d16] flex flex-col items-center justify-center space-y-4">
        <div className="w-12 h-12 rounded-xl bg-gradient-to-tr from-cyan-600 to-emerald-500 flex items-center justify-center shadow-2xl shadow-cyan-500/30 animate-pulse">
          <Database className="w-6 h-6 text-white" />
        </div>
        <div className="text-center">
          <h2 className="text-sm font-bold text-white tracking-wide">CONNECTING TO APEX DATABASE</h2>
          <p className="text-xs text-slate-400 mt-1 font-mono">Discovering tables, columns & relationships...</p>
        </div>
      </div>
    );
  }

  if (error && !schema) {
    return (
      <div className="w-screen h-screen bg-[#090d16] flex flex-col items-center justify-center p-6 text-center space-y-4">
        <div className="w-12 h-12 rounded-xl bg-rose-500/20 border border-rose-500/40 flex items-center justify-center text-rose-400">
          <AlertTriangle className="w-6 h-6" />
        </div>
        <div className="max-w-md">
          <h2 className="text-sm font-bold text-white">Database Connection Error</h2>
          <p className="text-xs text-rose-300 mt-1 font-mono">{error}</p>
          <p className="text-xs text-slate-400 mt-2">
            Please make sure the visualizer server is running on port 5055 and connected to Apex's Postgres database.
          </p>
          <button
            onClick={refreshAll}
            className="mt-4 px-4 py-2 rounded-lg bg-slate-800 hover:bg-slate-700 text-white text-xs font-semibold flex items-center space-x-2 mx-auto"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Retry Connection</span>
          </button>
        </div>
      </div>
    );
  }

  if (!schema) return null;

  return (
    <div className="w-screen h-screen flex flex-col overflow-hidden bg-[#090d16] text-slate-100 font-sans">
      {/* Top Navigation Bar */}
      <Header
        activeView={activeView}
        setActiveView={setActiveView}
        learningMode={learningMode}
        setLearningMode={setLearningMode}
        connectionStatus={connectionStatus}
        schema={schema}
        onRefresh={refreshAll}
        searchQuery={searchQuery}
        setSearchQuery={setSearchQuery}
        onSelectTable={(tableName) => {
          setSelectedTable(tableName);
          if (activeView === 'explorer') {
            setExplorerTable(tableName);
          }
        }}
      />

      {/* Learning Mode Walkthrough Top Banner */}
      {learningMode && journeys.length > 0 && (
        <JourneyWalkthrough
          journeys={journeys}
          activeJourneyId={activeJourneyId}
          onSelectJourney={setActiveJourneyId}
          currentStepIndex={currentStepIndex}
          onStepChange={setCurrentStepIndex}
          onClose={() => setLearningMode(false)}
          schema={schema}
        />
      )}

      {/* Main View Area */}
      <div className="flex-1 relative overflow-hidden">
        {activeView === 'map' ? (
          <>
            <MapCanvas
              tables={schema.tables}
              relationships={schema.relationships}
              domains={schema.domains}
              positions={positions}
              onUpdatePosition={updateNodePosition}
              selectedTable={selectedTable}
              onSelectTable={setSelectedTable}
              onOpenExplorer={handleOpenExplorer}
              onAutoArrange={autoArrangeForce}
              onResetLayout={resetLayout}
              journeyActiveTable={journeyActiveTable}
              recentChanges={recentChanges}
            />

            {/* Table Information Drawer */}
            {selectedTable && (
              <TableInfoDrawer
                tableName={selectedTable}
                schema={schema}
                onClose={() => setSelectedTable(null)}
                onSelectTable={(t) => setSelectedTable(t)}
                onOpenExplorer={handleOpenExplorer}
              />
            )}
          </>
        ) : (
          <TableExplorer
            schema={schema}
            selectedTable={explorerTable}
            onSelectTable={setExplorerTable}
            initialFilter={explorerFilter}
            onClearInitialFilter={() => setExplorerFilter(null)}
          />
        )}
      </div>
    </div>
  );
}

export default App;
