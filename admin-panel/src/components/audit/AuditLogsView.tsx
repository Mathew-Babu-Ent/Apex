import React, { useState } from 'react';
import { Search, Download } from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { formatDateTime } from '../../utils/formatters';

export const AuditLogsView: React.FC = () => {
  const { auditLogs, showToast } = useAdmin();

  const [searchTerm, setSearchTerm] = useState('');
  const [actionFilter, setActionFilter] = useState('ALL');

  const filteredLogs = auditLogs.filter((log) => {
    const matchesSearch =
      log.adminEmail.toLowerCase().includes(searchTerm.toLowerCase()) ||
      log.adminName.toLowerCase().includes(searchTerm.toLowerCase()) ||
      log.targetName.toLowerCase().includes(searchTerm.toLowerCase()) ||
      log.action.toLowerCase().includes(searchTerm.toLowerCase());

    const matchesAction = actionFilter === 'ALL' || log.action === actionFilter;
    return matchesSearch && matchesAction;
  });

  const handleExportCSV = () => {
    const headers = ['Timestamp', 'Admin Name', 'Admin Email', 'Action', 'Target Type', 'Target Name', 'IP Address', 'Details'];
    const rows = filteredLogs.map((l) => [
      `"${l.timestamp}"`,
      `"${l.adminName}"`,
      l.adminEmail,
      l.action,
      l.targetType,
      `"${l.targetName}"`,
      l.ipAddress,
      `"${JSON.stringify(l.details).replace(/"/g, '""')}"`,
    ]);

    const csvContent = [headers.join(','), ...rows.map((r) => r.join(','))].join('\n');
    const blob = new Blob([csvContent], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.setAttribute('download', `apex_audit_logs_${new Date().toISOString().slice(0, 10)}.csv`);
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
    showToast('Security audit log exported to CSV', 'success');
  };

  return (
    <div className="space-y-6">
      {/* Top Bar */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-4 flex flex-col md:flex-row md:items-center justify-between gap-4">
        <div className="relative flex-1 max-w-md">
          <Search className="w-4 h-4 text-slate-400 absolute left-3.5 top-1/2 -translate-y-1/2" />
          <input
            type="text"
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
            placeholder="Search audit trail by admin, action, customer..."
            className="w-full bg-slate-800/80 border border-slate-700/80 rounded-xl pl-9 pr-4 py-2 text-xs text-white placeholder-slate-400 focus:outline-none focus:border-indigo-500"
          />
        </div>

        <div className="flex items-center space-x-2 text-xs">
          <select
            value={actionFilter}
            onChange={(e) => setActionFilter(e.target.value)}
            className="bg-slate-800 border border-slate-700 rounded-xl px-3 py-1.5 text-slate-200 focus:outline-none"
          >
            <option value="ALL">All Recorded Actions</option>
            <option value="SUBSCRIPTION_PLAN_CHANGED">Plan Changed</option>
            <option value="TRIAL_EXTENDED">Trial Extended</option>
            <option value="TENANT_PROVISIONED">Tenant Provisioned</option>
            <option value="TENANT_SUSPENDED">Tenant Suspended</option>
            <option value="SAAS_INVOICE_PAID">Invoice Paid</option>
          </select>

          <button
            onClick={handleExportCSV}
            className="flex items-center space-x-1.5 px-3 py-1.5 rounded-xl bg-slate-800 text-slate-300 hover:text-white border border-slate-700 font-medium transition-all"
          >
            <Download className="w-3.5 h-3.5" />
            <span>Export Audit Trail</span>
          </button>
        </div>
      </div>

      {/* Audit Logs List */}
      <div
        tabIndex={0}
        role="region"
        aria-label="Super Admin Audit Trail Table"
        className="bg-slate-900 border border-slate-800 rounded-2xl overflow-x-auto shadow-sm"
      >
        <table className="w-full text-left text-xs border-collapse">
          <thead>
            <tr className="border-b border-slate-800 bg-slate-950/60 text-slate-400 font-semibold uppercase tracking-wider text-[11px]">
              <th className="py-3.5 px-4">Timestamp (AST)</th>
              <th className="py-3.5 px-4">Super Admin User</th>
              <th className="py-3.5 px-4">Action Type</th>
              <th className="py-3.5 px-4">Target Entity</th>
              <th className="py-3.5 px-4">Audit Payload / Reason</th>
              <th className="py-3.5 px-4 text-right">IP Address</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-800/60">
            {filteredLogs.length === 0 ? (
              <tr>
                <td colSpan={6} className="text-center py-12 text-slate-400">
                  No administrative actions found.
                </td>
              </tr>
            ) : (
              filteredLogs.map((log) => (
                <tr key={log.id} className="hover:bg-slate-800/40 transition-colors">
                  <td className="py-3 px-4 font-mono text-slate-400 whitespace-nowrap">
                    {formatDateTime(log.timestamp)}
                  </td>
                  <td className="py-3 px-4">
                    <div className="font-semibold text-slate-200">{log.adminName}</div>
                    <div className="text-[11px] text-slate-400">{log.adminEmail}</div>
                  </td>
                  <td className="py-3 px-4">
                    <span className="font-mono font-bold text-[10px] px-2 py-0.5 rounded bg-slate-800 text-indigo-400 border border-slate-700">
                      {log.action}
                    </span>
                  </td>
                  <td className="py-3 px-4 font-semibold text-white">
                    {log.targetName}
                  </td>
                  <td className="py-3 px-4 font-mono text-[11px] text-slate-400 max-w-xs truncate">
                    {JSON.stringify(log.details)}
                  </td>
                  <td className="py-3 px-4 text-right font-mono text-slate-400 text-[11px]">
                    {log.ipAddress}
                  </td>
                </tr>
              ))
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
};
