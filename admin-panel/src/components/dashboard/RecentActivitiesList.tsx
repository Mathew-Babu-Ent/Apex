import React from 'react';
import {
  Sparkles,
  ArrowUpCircle,
  Clock,
  Ban,
  CheckCircle2,
  UserPlus,
} from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { formatDateTime } from '../../utils/formatters';

export const RecentActivitiesList: React.FC = () => {
  const { auditLogs } = useAdmin();

  const recentLogs = auditLogs.slice(0, 6);

  const getActionIcon = (action: string) => {
    switch (action) {
      case 'SUBSCRIPTION_PLAN_CHANGED':
      case 'SUBSCRIPTION_EXTENDED':
      case 'TRIAL_EXTENDED':
        return <ArrowUpCircle className="w-4 h-4 text-indigo-400" />;
      case 'TENANT_PROVISIONED':
        return <UserPlus className="w-4 h-4 text-emerald-400" />;
      case 'TENANT_SUSPENDED':
        return <Ban className="w-4 h-4 text-rose-400" />;
      case 'TENANT_REACTIVATED':
      case 'SAAS_INVOICE_PAID':
      case 'PAYMENT_RECORDED':
        return <CheckCircle2 className="w-4 h-4 text-emerald-400" />;
      default:
        return <Sparkles className="w-4 h-4 text-sky-400" />;
    }
  };

  const getActionTitle = (log: (typeof recentLogs)[0]) => {
    switch (log.action) {
      case 'SUBSCRIPTION_PLAN_CHANGED':
        return `Subscription Tier Changed: ${log.targetName}`;
      case 'TRIAL_EXTENDED':
      case 'SUBSCRIPTION_EXTENDED':
        return `Trial Extended: ${log.targetName}`;
      case 'TENANT_PROVISIONED':
        return `New Customer Onboarded: ${log.targetName}`;
      case 'TENANT_SUSPENDED':
        return `Account Suspended: ${log.targetName}`;
      case 'TENANT_REACTIVATED':
        return `Account Reactivated: ${log.targetName}`;
      case 'SAAS_INVOICE_PAID':
      case 'PAYMENT_RECORDED':
        return `SaaS Payment Received: ${log.targetName}`;
      default:
        return `${log.action.replace(/_/g, ' ')} &bull; ${log.targetName}`;
    }
  };

  return (
    <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm">
      <div className="flex items-center justify-between mb-4">
        <div>
          <h3 className="text-base font-bold text-white tracking-tight">
            Recent Subscription & Admin Activity
          </h3>
          <p className="text-xs text-slate-400 mt-0.5">
            Real-time audit log of platform operations and lifecycle events
          </p>
        </div>
      </div>

      <div className="space-y-3">
        {recentLogs.length === 0 ? (
          <div className="py-8 text-center text-xs text-slate-500">
            No administrative or subscription events logged yet.
          </div>
        ) : (
          recentLogs.map((log) => (
          <div
            key={log.id}
            className="flex items-start justify-between p-3.5 rounded-xl bg-slate-800/30 border border-slate-800/80 hover:bg-slate-800/50 transition-all text-xs"
          >
            <div className="flex items-start space-x-3">
              <div className="p-2 rounded-lg bg-slate-800/80 mt-0.5 shrink-0">
                {getActionIcon(log.action)}
              </div>
              <div>
                <div className="font-semibold text-slate-200">{getActionTitle(log)}</div>
                <div className="text-slate-400 text-[11px] mt-0.5">
                  by <span className="text-slate-300 font-medium">{log.adminName}</span> &bull; IP{' '}
                  {log.ipAddress}
                </div>
                {log.details && (
                  <div className="text-[11px] text-slate-400 font-mono mt-1">
                    {Object.entries(log.details)
                      .map(([k, v]) => `${k}: ${v}`)
                      .join(' | ')}
                  </div>
                )}
              </div>
            </div>

            <div className="text-right text-[11px] text-slate-400 flex items-center space-x-1 shrink-0 ml-3">
              <Clock className="w-3 h-3" />
              <span>{formatDateTime(log.timestamp)}</span>
            </div>
          </div>
        )))}
      </div>
    </div>
  );
};
