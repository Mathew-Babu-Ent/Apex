import React from 'react';
import {
  ZoomIn,
  ZoomOut,
  Maximize2,
  RotateCcw,
  Network,
  Eye,
  EyeOff,
  GitFork,
  Filter,
} from 'lucide-react';
import { DomainInfo } from '../../types/visualizer';

interface MapControlsProps {
  zoom: number;
  onZoomIn: () => void;
  onZoomOut: () => void;
  onResetZoom: () => void;
  onFitView: () => void;
  onAutoArrange: () => void;
  onResetLayout: () => void;
  showLines: boolean;
  onToggleLines: () => void;
  onlyConnected: boolean;
  onToggleOnlyConnected: () => void;
  domains: DomainInfo[];
  selectedDomain: string | null;
  onSelectDomain: (dom: string | null) => void;
}

export const MapControls: React.FC<MapControlsProps> = ({
  zoom,
  onZoomIn,
  onZoomOut,
  onResetZoom,
  onFitView,
  onAutoArrange,
  onResetLayout,
  showLines,
  onToggleLines,
  onlyConnected,
  onToggleOnlyConnected,
  domains,
  selectedDomain,
  onSelectDomain,
}) => {
  return (
    <>
      {/* Top Left: Domain Filter Tabs */}
      <div className="absolute top-4 left-4 z-20 flex flex-wrap gap-1.5 max-w-2xl bg-slate-900/80 p-1.5 rounded-xl border border-slate-800/80 backdrop-blur-md shadow-xl">
        <button
          onClick={() => onSelectDomain(null)}
          className={`px-2.5 py-1 rounded-lg text-xs font-medium transition-all ${
            selectedDomain === null
              ? 'bg-slate-700 text-white shadow-sm'
              : 'text-slate-400 hover:text-slate-200 hover:bg-slate-800'
          }`}
        >
          All Domains
        </button>

        {domains.map((dom) => (
          <button
            key={dom.id}
            onClick={() => onSelectDomain(selectedDomain === dom.id ? null : dom.id)}
            className={`px-2.5 py-1 rounded-lg text-xs font-medium transition-all flex items-center space-x-1.5 ${
              selectedDomain === dom.id
                ? 'shadow-sm text-white'
                : 'text-slate-400 hover:text-slate-200 hover:bg-slate-800/60'
            }`}
            style={{
              backgroundColor: selectedDomain === dom.id ? `${dom.color}35` : undefined,
              borderColor: selectedDomain === dom.id ? dom.color : undefined,
              borderWidth: selectedDomain === dom.id ? '1px' : '0px',
            }}
          >
            <span
              className="w-2 h-2 rounded-full"
              style={{ backgroundColor: dom.color }}
            />
            <span>{dom.name}</span>
          </button>
        ))}
      </div>

      {/* Bottom Left: Canvas Controls Toolbar */}
      <div className="absolute bottom-6 left-6 z-20 flex items-center space-x-2 bg-slate-900/90 border border-slate-800/80 p-1 rounded-xl backdrop-blur-md shadow-2xl">
        {/* Zoom Controls */}
        <div className="flex items-center space-x-0.5 border-r border-slate-800 pr-1.5">
          <button
            onClick={onZoomOut}
            className="p-1.5 rounded-lg text-slate-400 hover:text-slate-200 hover:bg-slate-800 transition-colors"
            title="Zoom out"
          >
            <ZoomOut className="w-4 h-4" />
          </button>
          <button
            onClick={onResetZoom}
            className="px-2 py-1 text-xs font-mono font-medium text-slate-300 hover:text-white rounded-lg hover:bg-slate-800"
            title="Reset to 100%"
          >
            {Math.round(zoom * 100)}%
          </button>
          <button
            onClick={onZoomIn}
            className="p-1.5 rounded-lg text-slate-400 hover:text-slate-200 hover:bg-slate-800 transition-colors"
            title="Zoom in"
          >
            <ZoomIn className="w-4 h-4" />
          </button>
          <button
            onClick={onFitView}
            className="p-1.5 rounded-lg text-slate-400 hover:text-slate-200 hover:bg-slate-800 transition-colors"
            title="Fit all tables to screen"
          >
            <Maximize2 className="w-4 h-4" />
          </button>
        </div>

        {/* Layout Tools */}
        <div className="flex items-center space-x-1 border-r border-slate-800 pr-1.5">
          <button
            onClick={onAutoArrange}
            className="flex items-center space-x-1 px-2.5 py-1 text-xs font-medium text-slate-300 hover:text-cyan-400 hover:bg-slate-800 rounded-lg transition-colors"
            title="Auto arrange tables using physics simulation"
          >
            <Network className="w-3.5 h-3.5" />
            <span>Untangle</span>
          </button>

          <button
            onClick={onResetLayout}
            className="flex items-center space-x-1 px-2.5 py-1 text-xs font-medium text-slate-300 hover:text-cyan-400 hover:bg-slate-800 rounded-lg transition-colors"
            title="Reset to organized domain clusters"
          >
            <RotateCcw className="w-3.5 h-3.5" />
            <span>Domain Layout</span>
          </button>
        </div>

        {/* View Toggles */}
        <div className="flex items-center space-x-1">
          <button
            onClick={onToggleLines}
            className={`flex items-center space-x-1 px-2.5 py-1 text-xs font-medium rounded-lg transition-colors ${
              showLines
                ? 'bg-cyan-950/60 text-cyan-400 border border-cyan-800/50'
                : 'text-slate-400 hover:text-slate-200 hover:bg-slate-800'
            }`}
            title="Toggle relationship connection lines"
          >
            <GitFork className="w-3.5 h-3.5" />
            <span>Lines</span>
          </button>

          <button
            onClick={onToggleOnlyConnected}
            className={`flex items-center space-x-1 px-2.5 py-1 text-xs font-medium rounded-lg transition-colors ${
              onlyConnected
                ? 'bg-amber-950/60 text-amber-400 border border-amber-800/50'
                : 'text-slate-400 hover:text-slate-200 hover:bg-slate-800'
            }`}
            title="Show only tables directly connected to the selected table"
          >
            <Filter className="w-3.5 h-3.5" />
            <span>Connected Only</span>
          </button>
        </div>
      </div>
    </>
  );
};
