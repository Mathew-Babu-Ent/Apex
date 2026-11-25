import React from 'react';
import { RelationshipMeta, NodePosition } from '../../types/visualizer';

interface RelationshipLineProps {
  relationship: RelationshipMeta;
  sourcePos?: NodePosition;
  targetPos?: NodePosition;
  isHighlighted: boolean;
  isDimmed: boolean;
  onHoverLine: (rel: RelationshipMeta | null, pos?: { x: number; y: number }) => void;
}

export const RelationshipLine: React.FC<RelationshipLineProps> = ({
  relationship,
  sourcePos,
  targetPos,
  isHighlighted,
  isDimmed,
  onHoverLine,
}) => {
  if (!sourcePos || !targetPos) return null;

  const CARD_WIDTH = 270;
  const CARD_HEIGHT = 200;

  // Calculate center coordinates
  const x1 = sourcePos.x + CARD_WIDTH / 2;
  const y1 = sourcePos.y + CARD_HEIGHT / 2;
  const x2 = targetPos.x + CARD_WIDTH / 2;
  const y2 = targetPos.y + CARD_HEIGHT / 2;

  // Midpoint for curve control & tooltip positioning
  const midX = (x1 + x2) / 2;
  const midY = (y1 + y2) / 2;

  const dx = x2 - x1;
  const dy = y2 - y1;
  const distance = Math.sqrt(dx * dx + dy * dy);

  // Curved cubic bezier
  const curvature = Math.min(60, distance * 0.15);
  // Normal vector for smooth curve offset
  const nx = -dy / (distance || 1);
  const ny = dx / (distance || 1);

  const cx = midX + nx * curvature;
  const cy = midY + ny * curvature;

  const pathD = `M ${x1} ${y1} Q ${cx} ${cy} ${x2} ${y2}`;

  return (
    <g className="transition-opacity duration-200">
      {/* Invisible wider path for effortless mouse hover */}
      <path
        d={pathD}
        fill="none"
        stroke="transparent"
        strokeWidth={18}
        className="cursor-pointer"
        onMouseEnter={(e) => {
          onHoverLine(relationship, { x: midX, y: midY });
        }}
        onMouseLeave={() => {
          onHoverLine(null);
        }}
      />

      {/* Visible line */}
      <path
        d={pathD}
        fill="none"
        stroke={
          isHighlighted
            ? '#06b6d4'
            : isDimmed
            ? 'rgba(71, 85, 105, 0.15)'
            : 'rgba(100, 116, 139, 0.45)'
        }
        strokeWidth={isHighlighted ? 2.5 : 1.5}
        strokeDasharray={isHighlighted ? '6 4' : undefined}
        className={isHighlighted ? 'line-flowing' : ''}
        pointerEvents="none"
        markerEnd={isHighlighted ? 'url(#arrow-highlighted)' : 'url(#arrow-default)'}
      />
    </g>
  );
};
