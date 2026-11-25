import { useState, useEffect, useCallback, useRef } from 'react';
import { TableMeta, RelationshipMeta, NodePosition, DomainCategory } from '../types/visualizer';

export function useGraphLayout(tables: TableMeta[], relationships: RelationshipMeta[]) {
  const [positions, setPositions] = useState<Record<string, NodePosition>>({});
  const isDraggingRef = useRef<string | null>(null);

  // Compute structured domain cluster layout
  const computeDomainLayout = useCallback(() => {
    const newPositions: Record<string, NodePosition> = {};

    // Group tables by domain
    const domains: Record<DomainCategory, TableMeta[]> = {
      identity: [],
      pos: [],
      inventory: [],
      accounting: [],
      purchasing: [],
      audit: [],
    };

    for (const tbl of tables) {
      if (domains[tbl.domain]) {
        domains[tbl.domain].push(tbl);
      } else {
        domains.audit.push(tbl);
      }
    }

    // Cluster centers on a 2500 x 2000 canvas
    const clusterCenters: Record<DomainCategory, { x: number; y: number; cols: number }> = {
      identity: { x: 100, y: 100, cols: 3 },       // Top Left
      pos: { x: 1000, y: 100, cols: 3 },            // Top Center
      inventory: { x: 100, y: 800, cols: 3 },       // Mid Left
      accounting: { x: 1000, y: 800, cols: 3 },     // Mid Center
      purchasing: { x: 100, y: 1500, cols: 3 },     // Bottom Left
      audit: { x: 1000, y: 1500, cols: 3 },         // Bottom Center
    };

    const CARD_WIDTH = 270;
    const CARD_HEIGHT = 220;
    const GAP_X = 60;
    const GAP_Y = 60;

    for (const [dom, domTables] of Object.entries(domains) as [DomainCategory, TableMeta[]][]) {
      const center = clusterCenters[dom] || { x: 500, y: 500, cols: 3 };
      
      domTables.forEach((tbl, idx) => {
        const col = idx % center.cols;
        const row = Math.floor(idx / center.cols);
        newPositions[tbl.tableName] = {
          x: center.x + col * (CARD_WIDTH + GAP_X),
          y: center.y + row * (CARD_HEIGHT + GAP_Y),
        };
      });
    }

    setPositions(newPositions);
  }, [tables]);

  // Initial layout calculation
  useEffect(() => {
    if (tables.length > 0 && Object.keys(positions).length === 0) {
      computeDomainLayout();
    }
  }, [tables, computeDomainLayout, positions]);

  // Update position of a single dragged node
  const updateNodePosition = useCallback((tableName: string, newPos: NodePosition) => {
    setPositions((prev) => ({
      ...prev,
      [tableName]: newPos,
    }));
  }, []);

  // Force-directed simulation step to untangle connections
  const autoArrangeForce = useCallback(() => {
    setPositions((currentPositions) => {
      const nextPositions = { ...currentPositions };
      const tableNames = Object.keys(nextPositions);
      if (tableNames.length === 0) return currentPositions;

      // Simple iteration of repulsion + attraction
      const kRepel = 80000;
      const kAttract = 0.04;
      const damping = 0.85;

      for (let iter = 0; iter < 25; iter++) {
        const forces: Record<string, { fx: number; fy: number }> = {};
        for (const name of tableNames) {
          forces[name] = { fx: 0, fy: 0 };
        }

        // Repulsion between all nodes
        for (let i = 0; i < tableNames.length; i++) {
          for (let j = i + 1; j < tableNames.length; j++) {
            const n1 = tableNames[i];
            const n2 = tableNames[j];
            const p1 = nextPositions[n1];
            const p2 = nextPositions[n2];
            const dx = p1.x - p2.x;
            const dy = p1.y - p2.y;
            const dist = Math.sqrt(dx * dx + dy * dy) || 1;
            if (dist < 800) {
              const force = kRepel / (dist * dist);
              const fx = (dx / dist) * force;
              const fy = (dy / dist) * force;
              forces[n1].fx += fx;
              forces[n1].fy += fy;
              forces[n2].fx -= fx;
              forces[n2].fy -= fy;
            }
          }
        }

        // Attraction along foreign key relationships
        for (const rel of relationships) {
          const p1 = nextPositions[rel.fromTable];
          const p2 = nextPositions[rel.toTable];
          if (p1 && p2) {
            const dx = p2.x - p1.x;
            const dy = p2.y - p1.y;
            const dist = Math.sqrt(dx * dx + dy * dy) || 1;
            const force = (dist - 320) * kAttract;
            const fx = (dx / dist) * force;
            const fy = (dy / dist) * force;
            forces[rel.fromTable].fx += fx;
            forces[rel.fromTable].fy += fy;
            forces[rel.toTable].fx -= fx;
            forces[rel.toTable].fy -= fy;
          }
        }

        // Apply forces
        for (const name of tableNames) {
          nextPositions[name] = {
            x: Math.max(50, Math.min(2400, nextPositions[name].x + forces[name].fx * damping)),
            y: Math.max(50, Math.min(2200, nextPositions[name].y + forces[name].fy * damping)),
          };
        }
      }

      return nextPositions;
    });
  }, [relationships]);

  return {
    positions,
    updateNodePosition,
    resetLayout: computeDomainLayout,
    autoArrangeForce,
    isDraggingRef,
  };
}
