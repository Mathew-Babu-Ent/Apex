import React, { useState } from 'react';
import {
  Activity,
  Server,
  Database,
  Cpu,
  RefreshCw,
  Megaphone,
  Radio,
} from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { formatDate, formatDateTime, getStatusBadgeClass } from '../../utils/formatters';
import { BroadcastBannerModal } from './BroadcastBannerModal';

export const SystemHealthView: React.FC = () => {
  const {
    systemHealth,
    announcements,
    toggleAnnouncement,
    refreshHealthCheck,
    backendStatus,
    apiMode,
  } = useAdmin();

  const [isModalOpen, setIsModalOpen] = useState(false);
  const [isRefreshing, setIsRefreshing] = useState(false);

  const handleRefresh = async () => {
    setIsRefreshing(true);
    await refreshHealthCheck();
    setTimeout(() => setIsRefreshing(false), 500);
  };

  const getCategoryIcon = (category: string) => {
    switch (category) {
      case 'DATABASE':
        return <Database className="w-4 h-4 text-indigo-400" />;
      case 'API':
        return <Server className="w-4 h-4 text-cyan-400" />;
      case 'QUEUE':
        return <Cpu className="w-4 h-4 text-emerald-400" />;
      case 'OUTBOX':
        return <Radio className="w-4 h-4 text-amber-400" />;
      default:
        return <Activity className="w-4 h-4 text-purple-400" />;
    }
  };

  return (
    <div className="space-y-6">
      {/* Top Bar */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 flex flex-col md:flex-row md:items-center justify-between gap-4">
        <div>
          <div className="flex items-center space-x-2">
            <h2 className="text-base font-bold text-white tracking-tight">
              Platform Infrastructure & Cluster Health
            </h2>
            <span
              className={`px-2 py-0.5 rounded-full text-[10px] font-bold uppercase tracking-wider ${
                backendStatus.online
                  ? 'bg-emerald-500/10 text-emerald-400 border border-emerald-500/20'
                  : 'bg-amber-500/10 text-amber-400 border border-amber-500/20'
              }`}
            >
              {apiMode === 'LIVE_BACKEND'
                ? backendStatus.online
                  ? 'Fastify API Connected'
                  : 'Fastify Offline'
                : 'Standalone Mock Mode'}
            </span>
          </div>
          <p className="text-xs text-slate-400 mt-0.5">
            Real-time telemetry of PostgreSQL 16, Fastify REST engine, BullMQ outbox, and Redis
          </p>
        </div>

        <div className="flex items-center space-x-3">
          <button
            onClick={handleRefresh}
            className="flex items-center space-x-1.5 px-3 py-2 rounded-xl text-xs font-semibold bg-slate-800 hover:bg-slate-700 text-slate-200 border border-slate-700 transition-all"
          >
            <RefreshCw className={`w-3.5 h-3.5 ${isRefreshing ? 'animate-spin' : ''}`} />
            <span>Probe Cluster</span>
          </button>

          <button
            onClick={() => setIsModalOpen(true)}
            className="flex items-center space-x-1.5 px-3.5 py-2 rounded-xl text-xs font-semibold bg-amber-500 hover:bg-amber-400 text-slate-950 font-bold shadow-md shadow-amber-500/20 transition-all"
          >
            <Megaphone className="w-3.5 h-3.5" />
            <span>Broadcast Alert</span>
          </button>
        </div>
      </div>

      {/* Health Metrics Grid */}
      <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
        {systemHealth.map((m) => (
          <div
            key={m.serviceName}
            className="p-5 rounded-2xl bg-slate-900 border border-slate-800 shadow-sm flex flex-col justify-between"
          >
            <div>
              <div className="flex items-center justify-between mb-3">
                <div className="flex items-center space-x-2">
                  <div className="p-2 rounded-xl bg-slate-800/80 border border-slate-700/60">
                    {getCategoryIcon(m.category)}
                  </div>
                  <div>
                    <h3 className="font-bold text-white text-xs">{m.serviceName}</h3>
                    <span className="text-[10px] text-slate-400 font-mono uppercase">
                      {m.category}
                    </span>
                  </div>
                </div>

                <span
                  className={`text-[10px] font-bold uppercase px-2 py-0.5 rounded-full ${getStatusBadgeClass(
                    m.status
                  )}`}
                >
                  {m.status}
                </span>
              </div>

              <div className="grid grid-cols-2 gap-2 my-3 py-2 border-y border-slate-800/80 text-xs">
                <div>
                  <span className="text-slate-400 text-[10px] block">Latency</span>
                  <span className="font-mono font-bold text-white">{m.latencyMs} ms</span>
                </div>
                <div>
                  <span className="text-slate-400 text-[10px] block">30-Day SLA</span>
                  <span className="font-mono font-bold text-emerald-400">{m.uptimePct}%</span>
                </div>
              </div>

              <p className="text-xs text-slate-400">{m.details}</p>
            </div>

            <div className="mt-4 pt-2 text-[10px] text-slate-400 flex items-center justify-between">
              <span>Telemetry: Live</span>
              <span>Updated {formatDateTime(m.lastChecked)}</span>
            </div>
          </div>
        ))}
      </div>

      {/* Broadcast Announcements Section */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm">
        <div className="flex items-center justify-between mb-4">
          <div>
            <h3 className="text-base font-bold text-white tracking-tight">
              Active Customer Broadcast Banners
            </h3>
            <p className="text-xs text-slate-400 mt-0.5">
              Urgent alerts shown across connected Flutter POS apps and merchant dashboards
            </p>
          </div>
        </div>

        {announcements.length === 0 ? (
          <div className="text-center py-8 text-xs text-slate-400">
            No active broadcast announcements running.
          </div>
        ) : (
          <div className="space-y-3">
            {announcements.map((ann) => (
              <div
                key={ann.id}
                className={`p-4 rounded-xl border flex flex-col md:flex-row md:items-center justify-between gap-3 text-xs ${
                  ann.isActive
                    ? 'bg-amber-500/10 border-amber-500/30'
                    : 'bg-slate-800/30 border-slate-800 opacity-60'
                }`}
              >
                <div className="flex items-start space-x-3">
                  <Megaphone className="w-4 h-4 text-amber-400 mt-0.5 shrink-0" />
                  <div>
                    <div className="flex items-center space-x-2">
                      <span className="font-bold text-white text-sm">{ann.title}</span>
                      <span className="text-[10px] px-1.5 py-0.2 rounded bg-slate-800 text-slate-300 font-mono">
                        Audience: {ann.targetAudience}
                      </span>
                    </div>
                    <p className="text-slate-300 text-xs mt-1">{ann.message}</p>
                    <div className="text-[11px] text-slate-400 mt-1.5">
                      Active: {formatDate(ann.activeFrom)} &rarr; {formatDate(ann.activeUntil)}
                    </div>
                  </div>
                </div>

                <div className="flex items-center space-x-2 shrink-0 self-end md:self-auto">
                  <button
                    onClick={() => toggleAnnouncement(ann.id)}
                    className={`px-3 py-1.5 rounded-lg text-xs font-semibold border transition-all ${
                      ann.isActive
                        ? 'bg-rose-500/10 text-rose-400 border-rose-500/30 hover:bg-rose-500/20'
                        : 'bg-emerald-500/10 text-emerald-400 border-emerald-500/30 hover:bg-emerald-500/20'
                    }`}
                  >
                    {ann.isActive ? 'Withdraw Banner' : 'Re-publish'}
                  </button>
                </div>
              </div>
            ))}
          </div>
        )}
      </div>

      {isModalOpen && <BroadcastBannerModal onClose={() => setIsModalOpen(false)} />}
    </div>
  );
};
