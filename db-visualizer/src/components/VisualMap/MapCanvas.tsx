import React, { useRef, useState, useCallback, useEffect } from 'react';
import { TableMeta, RelationshipMeta, NodePosition, DomainInfo } from '../../types/visualizer';
import { TableNode } from './TableNode';
import { RelationshipLine } from './RelationshipLine';
import { MapControls } from './MapControls';
import { MiniMap } from './MiniMap';

interface MapCanvasProps {
  tables: TableMeta[];
  relationships: RelationshipMeta[];
  domains: DomainInfo[];
  positions: Record<string, NodePosition>;
  onUpdatePosition: (tableName: string, pos: NodePosition) => void;
  selectedTable: string | null;
  onSelectTable: (tableName: string | null) => void;
  onOpenExplorer: (tableName: string) => void;
  onAutoArrange: () => void;
  onResetLayout: () => void;
  journeyActiveTable: string | null;
  recentChanges: { table: string; delta: number; timestamp: number }[];
}

export const MapCanvas: React.FC<MapCanvasProps> = ({
  tables,
  relationships,
  domains,
  positions,
  onUpdatePosition,
  selectedTable,
  onSelectTable,
  onOpenExplorer,
  onAutoArrange,
  onResetLayout,
  journeyActiveTable,
  recentChanges,
}) => {
  const containerRef = useRef<HTMLDivElement>(null);
  const [zoom, setZoom] = useState(0.85);
  const [pan, setPan] = useState({ x: 80, y: 40 });
  const [isPanning, setIsPanning] = useState(false);
  const [panStart, setPanStart] = useState({ x: 0, y: 0 });

  // Dragging single node state
  const [draggingNode, setDraggingNode] = useState<{
    tableName: string;
    startX: number;
    startY: number;
    origX: number;
    origY: number;
  } | null>(null);

  // Hovered relationship line tooltip state
  const [hoveredRel, setHoveredRel] = useState<{
    rel: RelationshipMeta;
    pos: { x: number; y: number };
  } | null>(null);

  // Toggles
  const [showLines, setShowLines] = useState(true);
  const [onlyConnected, setOnlyConnected] = useState(false);
  const [selectedDomain, setSelectedDomain] = useState<string | null>(null);

  // Compute connected neighbors
  const neighbors = React.useMemo(() => {
    if (!selectedTable) return new Set<string>();
    const set = new Set<string>();
    for (const rel of relationships) {
      if (rel.fromTable === selectedTable) set.add(rel.toTable);
      if (rel.toTable === selectedTable) set.add(rel.fromTable);
    }
    return set;
  }, [selectedTable, relationships]);

  // Viewport size tracking for minimap
  const [viewportSize, setViewportSize] = useState({ width: 1200, height: 800 });
  useEffect(() => {
    const updateSize = () => {
      if (containerRef.current) {
        setViewportSize({
          width: containerRef.current.clientWidth,
          height: containerRef.current.clientHeight,
        });
      }
    };
    updateSize();
    window.addEventListener('resize', updateSize);
    return () => window.removeEventListener('resize', updateSize);
  }, []);

  // Center on a specific table when selected or in learning journey
  const centerOnTable = useCallback(
    (tableName: string) => {
      const pos = positions[tableName];
      if (!pos || !containerRef.current) return;
      const cw = containerRef.current.clientWidth;
      const ch = containerRef.current.clientHeight;

      const targetX = cw / 2 - (pos.x + 135) * zoom;
      const targetY = ch / 2 - (pos.y + 110) * zoom;

      setPan({ x: targetX, y: targetY });
    },
    [positions, zoom]
  );

  // Auto center when journey table changes
  useEffect(() => {
    if (journeyActiveTable) {
      centerOnTable(journeyActiveTable);
    }
  }, [journeyActiveTable, centerOnTable]);

  // Mouse wheel zoom with focal point
  const handleWheel = (e: React.WheelEvent) => {
    e.preventDefault();
    const zoomFactor = e.deltaY < 0 ? 1.08 : 0.92;
    const newZoom = Math.min(2.5, Math.max(0.25, zoom * zoomFactor));

    if (!containerRef.current) return;
    const rect = containerRef.current.getBoundingClientRect();
    const mouseX = e.clientX - rect.left;
    const mouseY = e.clientY - rect.top;

    // Zoom towards mouse pointer
    const newPanX = mouseX - (mouseX - pan.x) * (newZoom / zoom);
    const newPanY = mouseY - (mouseY - pan.y) * (newZoom / zoom);

    setZoom(newZoom);
    setPan({ x: newPanX, y: newPanY });
  };

  // Canvas pan handlers
  const handleMouseDown = (e: React.MouseEvent) => {
    // Only pan on background click
    if ((e.target as HTMLElement).closest('.cursor-grab')) return;
    setIsPanning(true);
    setPanStart({ x: e.clientX - pan.x, y: e.clientY - pan.y });
  };

  const handleMouseMove = (e: React.MouseEvent) => {
    if (isPanning) {
      setPan({
        x: e.clientX - panStart.x,
        y: e.clientY - panStart.y,
      });
    } else if (draggingNode) {
      const dx = (e.clientX - draggingNode.startX) / zoom;
      const dy = (e.clientY - draggingNode.startY) / zoom;
      onUpdatePosition(draggingNode.tableName, {
        x: Math.max(0, draggingNode.origX + dx),
        y: Math.max(0, draggingNode.origY + dy),
      });
    }
  };

  const handleMouseUp = () => {
    setIsPanning(false);
    setDraggingNode(null);
  };

  const handleStartDrag = (tableName: string, e: React.MouseEvent) => {
    e.stopPropagation();
    const pos = positions[tableName] || { x: 0, y: 0 };
    setDraggingNode({
      tableName,
      startX: e.clientX,
      startY: e.clientY,
      origX: pos.x,
      origY: pos.y,
    });
  };

  // Fit View
  const handleFitView = () => {
    if (!containerRef.current || tables.length === 0) return;
    let minX = Infinity,
      minY = Infinity,
      maxX = -Infinity,
      maxY = -Infinity;

    for (const tbl of tables) {
      const pos = positions[tbl.tableName];
      if (pos) {
        minX = Math.min(minX, pos.x);
        minY = Math.min(minY, pos.y);
        maxX = Math.max(maxX, pos.x + 280);
        maxY = Math.max(maxY, pos.y + 240);
      }
    }

    const cw = containerRef.current.clientWidth - 100;
    const ch = containerRef.current.clientHeight - 100;
    const boundsW = maxX - minX || 1000;
    const boundsH = maxY - minY || 1000;

    const fitZoom = Math.min(1.2, Math.min(cw / boundsW, ch / boundsH));
    const fitPanX = (containerRef.current.clientWidth - boundsW * fitZoom) / 2 - minX * fitZoom;
    const fitPanY = (containerRef.current.clientHeight - boundsH * fitZoom) / 2 - minY * fitZoom;

    setZoom(fitZoom);
    setPan({ x: fitPanX, y: fitPanY });
  };

  // Filter tables by domain and "onlyConnected"
  const visibleTables = React.useMemo(() => {
    return tables.filter((t) => {
      if (selectedDomain && t.domain !== selectedDomain) return false;
      if (onlyConnected && selectedTable) {
        return t.tableName === selectedTable || neighbors.has(t.tableName);
      }
      return true;
    });
  }, [tables, selectedDomain, onlyConnected, selectedTable, neighbors]);

  return (
    <div
      ref={containerRef}
      onWheel={handleWheel}
      onMouseDown={handleMouseDown}
      onMouseMove={handleMouseMove}
      onMouseUp={handleMouseUp}
      onClick={() => onSelectTable(null)}
      className="relative w-full h-full overflow-hidden bg-[#090d16] canvas-grid select-none cursor-default"
    >
      {/* Map Controls */}
      <MapControls
        zoom={zoom}
        onZoomIn={() => setZoom((z) => Math.min(2.5, z * 1.15))}
        onZoomOut={() => setZoom((z) => Math.max(0.25, z * 0.85))}
        onResetZoom={() => setZoom(1.0)}
        onFitView={handleFitView}
        onAutoArrange={onAutoArrange}
        onResetLayout={onResetLayout}
        showLines={showLines}
        onToggleLines={() => setShowLines(!showLines)}
        onlyConnected={onlyConnected}
        onToggleOnlyConnected={() => setOnlyConnected(!onlyConnected)}
        domains={domains}
        selectedDomain={selectedDomain}
        onSelectDomain={setSelectedDomain}
      />

      {/* MiniMap */}
      <MiniMap
        tables={tables}
        positions={positions}
        pan={pan}
        zoom={zoom}
        viewportSize={viewportSize}
        onMiniMapClick={(cx, cy) => {
          if (!containerRef.current) return;
          const cw = containerRef.current.clientWidth;
          const ch = containerRef.current.clientHeight;
          setPan({
            x: cw / 2 - cx * zoom,
            y: ch / 2 - cy * zoom,
          });
        }}
      />

      {/* Canvas Viewport (Transformed by pan & zoom) */}
      <div
        style={{
          transform: `translate(${pan.x}px, ${pan.y}px) scale(${zoom})`,
          transformOrigin: '0 0',
          width: 3200,
          height: 2600,
        }}
        className="absolute top-0 left-0"
      >
        {/* SVG Relationship Lines Layer */}
        {showLines && (
          <svg className="absolute top-0 left-0 w-full h-full pointer-events-auto">
            <defs>
              <marker
                id="arrow-default"
                viewBox="0 0 10 10"
                refX="8"
                refY="5"
                markerWidth="6"
                markerHeight="6"
                orient="auto-start-reverse"
              >
                <path d="M 0 1 L 9 5 L 0 9 z" fill="rgba(100, 116, 139, 0.6)" />
              </marker>
              <marker
                id="arrow-highlighted"
                viewBox="0 0 10 10"
                refX="8"
                refY="5"
                markerWidth="7"
                markerHeight="7"
                orient="auto-start-reverse"
              >
                <path d="M 0 1 L 9 5 L 0 9 z" fill="#06b6d4" />
              </marker>
            </defs>

            {relationships.map((rel) => {
              const isHighlighted =
                selectedTable !== null &&
                (rel.fromTable === selectedTable || rel.toTable === selectedTable);
              const isDimmed =
                selectedTable !== null &&
                rel.fromTable !== selectedTable &&
                rel.toTable !== selectedTable;

              // Hide lines to filtered-out tables
              if (
                !visibleTables.some((t) => t.tableName === rel.fromTable) ||
                !visibleTables.some((t) => t.tableName === rel.toTable)
              ) {
                return null;
              }

              return (
                <RelationshipLine
                  key={rel.id}
                  relationship={rel}
                  sourcePos={positions[rel.fromTable]}
                  targetPos={positions[rel.toTable]}
                  isHighlighted={isHighlighted}
                  isDimmed={isDimmed}
                  onHoverLine={(hovered, pos) => {
                    if (hovered && pos) {
                      setHoveredRel({ rel: hovered, pos });
                    } else {
                      setHoveredRel(null);
                    }
                  }}
                />
              );
            })}
          </svg>
        )}

        {/* Hover Relationship Explanation Tooltip */}
        {hoveredRel && (
          <div
            style={{
              left: hoveredRel.pos.x,
              top: hoveredRel.pos.y - 20,
              transform: 'translate(-50%, -100%)',
            }}
            className="absolute z-50 pointer-events-none bg-slate-900 border border-cyan-500/80 p-3 rounded-xl shadow-2xl backdrop-blur-md max-w-sm text-xs animate-in fade-in zoom-in-95 duration-150"
          >
            <div className="flex items-center space-x-1.5 text-cyan-400 font-mono font-semibold mb-1">
              <span>{hoveredRel.rel.fromTable}</span>
              <span>➔</span>
              <span>{hoveredRel.rel.toTable}</span>
            </div>
            <p className="text-slate-200 leading-relaxed font-sans">{hoveredRel.rel.explanation}</p>
            <div className="mt-1.5 pt-1.5 border-t border-slate-800 text-[10px] text-slate-400 font-mono">
              FK Column: <span className="text-amber-300">{hoveredRel.rel.fromColumn}</span>
            </div>
          </div>
        )}

        {/* HTML Table Nodes Layer */}
        {visibleTables.map((tbl) => {
          const pos = positions[tbl.tableName] || { x: 100, y: 100 };
          const isSelected = selectedTable === tbl.tableName;
          const isNeighbor = neighbors.has(tbl.tableName);
          const isDimmed = selectedTable !== null && !isSelected && !isNeighbor;
          const isJourneyActive = journeyActiveTable === tbl.tableName;

          // Check if this table recently updated in last 4 seconds
          const justUpdated = recentChanges.some(
            (c) => c.table === tbl.tableName && Date.now() - c.timestamp < 4000
          );

          return (
            <TableNode
              key={tbl.tableName}
              table={tbl}
              position={pos}
              isSelected={isSelected}
              isNeighbor={isNeighbor}
              isDimmed={isDimmed}
              isJourneyActive={isJourneyActive}
              onSelect={(name) => onSelectTable(name === selectedTable ? null : name)}
              onOpenExplorer={onOpenExplorer}
              onStartDrag={handleStartDrag}
              justUpdated={justUpdated}
            />
          );
        })}
      </div>
    </div>
  );
};
