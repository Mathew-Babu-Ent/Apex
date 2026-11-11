import React from 'react';
import { ArrowUpRight, ArrowDownRight } from 'lucide-react';

interface MetricCardProps {
  title: string;
  value: string;
  subtext?: string;
  changePct?: number;
  icon: React.ComponentType<{ className?: string }>;
  accentColor?: 'indigo' | 'emerald' | 'amber' | 'cyan' | 'purple';
}

export const MetricCard: React.FC<MetricCardProps> = ({
  title,
  value,
  subtext,
  changePct,
  icon: Icon,
  accentColor = 'indigo',
}) => {
  const getAccentStyles = () => {
    switch (accentColor) {
      case 'emerald':
        return 'from-emerald-500/20 to-emerald-500/5 text-emerald-400 border-emerald-500/30';
      case 'amber':
        return 'from-amber-500/20 to-amber-500/5 text-amber-400 border-amber-500/30';
      case 'cyan':
        return 'from-cyan-500/20 to-cyan-500/5 text-cyan-400 border-cyan-500/30';
      case 'purple':
        return 'from-purple-500/20 to-purple-500/5 text-purple-400 border-purple-500/30';
      default:
        return 'from-indigo-500/20 to-indigo-500/5 text-indigo-400 border-indigo-500/30';
    }
  };

  return (
    <div className="bg-slate-900 border border-slate-800 rounded-2xl p-5 hover:border-slate-700/80 transition-all shadow-sm">
      <div className="flex items-center justify-between mb-3">
        <span className="text-xs font-medium text-slate-400 uppercase tracking-wider">
          {title}
        </span>
        <div
          className={`w-9 h-9 rounded-xl bg-gradient-to-br flex items-center justify-center border ${getAccentStyles()}`}
        >
          <Icon className="w-4 h-4" />
        </div>
      </div>

      <div className="flex items-baseline space-x-2">
        <span className="text-2xl font-bold text-white tracking-tight">{value}</span>
        {changePct !== undefined && (
          <span
            className={`text-xs font-semibold flex items-center ${
              changePct >= 0 ? 'text-emerald-400' : 'text-rose-400'
            }`}
          >
            {changePct >= 0 ? (
              <ArrowUpRight className="w-3.5 h-3.5 mr-0.5" />
            ) : (
              <ArrowDownRight className="w-3.5 h-3.5 mr-0.5" />
            )}
            {Math.abs(changePct)}%
          </span>
        )}
      </div>

      {subtext && <p className="text-xs text-slate-400 mt-1.5">{subtext}</p>}
    </div>
  );
};
