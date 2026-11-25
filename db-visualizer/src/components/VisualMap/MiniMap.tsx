import React from 'react';
import { TableMeta, NodePosition } from '../../types/visualizer';

interface MiniMapProps {
  tables: TableMeta[];
  positions: Record<string, NodePosition>;
  pan: { x: number; y: number };
  zoom: number;
  viewportSize: { width: number; height: number };
  onMiniMapClick: (x: number, y: number) => void;
}

export const MiniMap: React.FC<MiniMapProps> = ({
  tables,
  positions,
  pan,
  zoom,
  viewportSize,
  onMiniMapClick,
}) => {
  const MAP_W = 180;
  const MAP_H = 130;
  const CANVAS_W = 2800;
  const CANVAS_H = 2200;

  const scaleX = MAP_W / CANVAS_W;
  const scaleY = MAP_H / CANVAS_H;

  // Viewport rectangle calculation
  const vpX = Math.max(0, (-pan.x / zoom) * scaleX);
  const vpY = Math.max(0, (-pan.y / zoom) * scaleY);
  const vpW = Math.min(MAP_W, (viewportSize.width / zoom) * scaleX);
  const vpH = Math.min(MAP_H, (viewportSize.height / zoom) * scaleY);

  return (
    <div
      style={{ width: MAP_W, height: MAP_H }}
      className="absolute bottom-6 right-6 z-20 bg-slate-900/90 border border-slate-800 rounded-xl overflow-hidden backdrop-blur-md shadow-2xl cursor-crosshair hidden sm:block"
      onClick={(e) => {
        const rect = e.currentTarget.getBoundingClientRect();
        const clickX = e.clientX - rect.left;
        const clickY = e.clientY - rect.top;
        const targetCanvasX = clickX / scaleX;
        const targetCanvasY = clickY / scaleY;
        onMiniMapClick(targetCanvasX, targetCanvasY);
      }}
    >
      <div className="relative w-full h-full bg-[#080c14]">
        {/* Table Dots */}
        {tables.map((tbl) => {
          const pos = positions[tbl.tableName];
          if (!pos) return null;
          return (
            <div
              key={tbl.tableName}
              style={{
                left: pos.x * scaleX,
                top: pos.y * scaleY,
                width: 5,
                height: 4,
                backgroundColor: tbl.domainColor,
              }}
              className="absolute rounded-sm opacity-80"
              title={tbl.friendlyName}
            />
          );
        })}

        {/* Viewport Box */}
        <div
          style={{
            left: vpX,
            top: vpY,
            width: Math.max(12, vpW),
            height: Math.max(8, vpH),
          }}
          className="absolute border border-cyan-400 bg-cyan-500/15 pointer-events-none rounded-sm transition-all duration-75"
        />
      </div>
    </div>
  );
};
