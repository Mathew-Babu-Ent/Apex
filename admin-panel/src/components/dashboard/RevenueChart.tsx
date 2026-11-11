import React, { useState } from 'react';
import { TrendingUp, DollarSign, Calendar } from 'lucide-react';
import { useAdmin } from '../../context/AdminContext';
import { formatBHD } from '../../utils/formatters';

export const RevenueChart: React.FC = () => {
  const { revenueTrends, metrics } = useAdmin();
  const [hoveredIndex, setHoveredIndex] = useState<number | null>(null);

  if (!revenueTrends || revenueTrends.length === 0) {
    return (
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm flex flex-col items-center justify-center min-h-[260px] text-center">
        <TrendingUp className="w-8 h-8 text-slate-600 mb-2" />
        <h3 className="text-sm font-bold text-slate-300">No Revenue Trajectory Recorded Yet</h3>
        <p className="text-xs text-slate-500 mt-1 max-w-sm">
          Once real merchant accounts are onboarded and active subscriptions begin, your 6-month MRR curve will render automatically here.
        </p>
      </div>
    );
  }

  const maxVal = Math.max(...revenueTrends.map((d) => d.mrrBHD)) * 1.15;
  const chartHeight = 200;
  const chartWidth = 580;
  const paddingX = 40;
  const paddingY = 20;

  const getX = (index: number) => {
    return paddingX + (index / (revenueTrends.length - 1)) * (chartWidth - paddingX * 2);
  };

  const getY = (val: number) => {
    return chartHeight - paddingY - (val / maxVal) * (chartHeight - paddingY * 2);
  };

  // Build SVG Path
  const points = revenueTrends.map((d, i) => `${getX(i)},${getY(d.mrrBHD)}`).join(' ');
  const areaPoints = `${getX(0)},${chartHeight - paddingY} ${points} ${getX(
    revenueTrends.length - 1
  )},${chartHeight - paddingY}`;

  return (
    <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm">
      <div className="flex items-center justify-between mb-4">
        <div>
          <div className="flex items-center space-x-2">
            <h3 className="text-base font-bold text-white tracking-tight">
              Monthly Recurring Revenue (MRR) Trajectory
            </h3>
            <span className="text-xs font-semibold px-2 py-0.5 rounded-full bg-emerald-500/10 text-emerald-400 border border-emerald-500/20">
              +{metrics.mrrGrowthPct}% MoM
            </span>
          </div>
          <p className="text-xs text-slate-400 mt-0.5">
            Realized subscription run rate across Bahrain B2B customers
          </p>
        </div>

        <div className="flex items-center space-x-3 text-xs">
          <div className="flex items-center space-x-1.5 text-slate-300">
            <span className="w-3 h-3 rounded-full bg-indigo-500 inline-block" />
            <span>MRR (BHD)</span>
          </div>
          <div className="flex items-center space-x-1.5 text-slate-400">
            <span className="w-3 h-3 rounded-full bg-cyan-400/40 inline-block" />
            <span>Net New</span>
          </div>
        </div>
      </div>

      {/* SVG Chart */}
      <div className="relative w-full overflow-hidden">
        <svg
          viewBox={`0 0 ${chartWidth} ${chartHeight}`}
          className="w-full h-52 overflow-visible"
        >
          <defs>
            <linearGradient id="mrrGradient" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0%" stopColor="#6366f1" stopOpacity="0.4" />
              <stop offset="100%" stopColor="#6366f1" stopOpacity="0.0" />
            </linearGradient>
          </defs>

          {/* Grid lines */}
          {[0, 0.25, 0.5, 0.75, 1].map((pct) => {
            const y = chartHeight - paddingY - pct * (chartHeight - paddingY * 2);
            const val = maxVal * pct;
            return (
              <g key={pct}>
                <line
                  x1={paddingX}
                  y1={y}
                  x2={chartWidth - paddingX}
                  y2={y}
                  stroke="#1e293b"
                  strokeDasharray="4 4"
                />
                <text
                  x={paddingX - 10}
                  y={y + 3}
                  textAnchor="end"
                  className="text-[9px] fill-slate-500 font-mono"
                >
                  {Math.round(val)}
                </text>
              </g>
            );
          })}

          {/* Area fill */}
          <polygon points={areaPoints} fill="url(#mrrGradient)" />

          {/* Trend line */}
          <polyline
            fill="none"
            stroke="#6366f1"
            strokeWidth="3"
            strokeLinecap="round"
            strokeLinejoin="round"
            points={points}
          />

          {/* Data dots & tooltips */}
          {revenueTrends.map((d, i) => {
            const x = getX(i);
            const y = getY(d.mrrBHD);
            const isHovered = hoveredIndex === i;

            return (
              <g
                key={d.month}
                onMouseEnter={() => setHoveredIndex(i)}
                onMouseLeave={() => setHoveredIndex(null)}
                className="cursor-pointer"
              >
                <circle
                  cx={x}
                  cy={y}
                  r={isHovered ? 6 : 4}
                  className="fill-indigo-400 stroke-slate-900 transition-all"
                  strokeWidth="2"
                />
                <text
                  x={x}
                  y={chartHeight - 4}
                  textAnchor="middle"
                  className={`text-[10px] font-medium transition-colors ${
                    isHovered ? 'fill-indigo-300 font-bold' : 'fill-slate-400'
                  }`}
                >
                  {d.month.split(' ')[0]}
                </text>
              </g>
            );
          })}
        </svg>

        {/* Hover Tooltip Overlay */}
        {hoveredIndex !== null && (
          <div
            className="absolute top-2 left-1/2 transform -translate-x-1/2 bg-slate-950/95 border border-indigo-500/40 p-2.5 rounded-xl shadow-xl text-xs flex items-center space-x-4 pointer-events-none backdrop-blur-md"
          >
            <div>
              <span className="text-[10px] uppercase text-slate-400 block font-semibold">
                {revenueTrends[hoveredIndex].month}
              </span>
              <span className="font-bold text-white text-sm">
                {formatBHD(revenueTrends[hoveredIndex].mrrBHD)}
              </span>
            </div>
            <div className="border-l border-slate-800 pl-3">
              <span className="text-[10px] uppercase text-slate-400 block font-semibold">
                Net Additions
              </span>
              <span className="font-semibold text-emerald-400">
                +{formatBHD(revenueTrends[hoveredIndex].netNewBHD)}
              </span>
            </div>
            <div className="border-l border-slate-800 pl-3">
              <span className="text-[10px] uppercase text-slate-400 block font-semibold">
                Active Customers
              </span>
              <span className="font-semibold text-indigo-300">
                {revenueTrends[hoveredIndex].activeTenants} companies
              </span>
            </div>
          </div>
        )}
      </div>
    </div>
  );
};
