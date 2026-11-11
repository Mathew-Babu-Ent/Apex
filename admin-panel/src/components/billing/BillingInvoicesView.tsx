import React, { useState } from 'react';
import { Search, Eye } from 'lucide-react';
import { useAdmin } from '../../context/AdminContext';
import { SaaSInvoice } from '../../types/invoice';
import { formatBHD, formatDate, getStatusBadgeClass } from '../../utils/formatters';
import { InvoiceDetailModal } from './InvoiceDetailModal';
import { RecordPaymentModal } from './RecordPaymentModal';

export const BillingInvoicesView: React.FC = () => {
  const { invoices, showToast } = useAdmin();

  const [searchTerm, setSearchTerm] = useState('');
  const [statusFilter, setStatusFilter] = useState('ALL');

  const [selectedInvoiceForDetail, setSelectedInvoiceForDetail] = useState<SaaSInvoice | null>(null);
  const [selectedInvoiceForPay, setSelectedInvoiceForPay] = useState<SaaSInvoice | null>(null);

  const totalInvoiced = invoices.reduce((s, i) => s + i.totalBHD, 0);
  const totalCollected = invoices.filter((i) => i.status === 'PAID').reduce((s, i) => s + i.totalBHD, 0);
  const totalPending = invoices.filter((i) => i.status === 'PENDING').reduce((s, i) => s + i.totalBHD, 0);
  const totalOverdue = invoices.filter((i) => i.status === 'OVERDUE').reduce((s, i) => s + i.totalBHD, 0);

  const filteredInvoices = invoices.filter((inv) => {
    const matchesSearch =
      inv.invoiceNumber.toLowerCase().includes(searchTerm.toLowerCase()) ||
      inv.tenantName.toLowerCase().includes(searchTerm.toLowerCase()) ||
      inv.tenantCrNumber.toLowerCase().includes(searchTerm.toLowerCase());

    const matchesStatus = statusFilter === 'ALL' || inv.status === statusFilter;
    return matchesSearch && matchesStatus;
  });

  return (
    <div className="space-y-6">
      {/* 4 Invoicing Summary Cards */}
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
        <div className="p-4 rounded-2xl bg-slate-900 border border-slate-800">
          <span className="text-xs font-semibold text-slate-400 block mb-1">
            Total Invoiced (Gross)
          </span>
          <span className="text-xl font-bold text-white font-mono">{formatBHD(totalInvoiced)}</span>
          <span className="text-[11px] text-slate-400 block mt-1">{invoices.length} total invoices</span>
        </div>

        <div className="p-4 rounded-2xl bg-slate-900 border border-slate-800">
          <span className="text-xs font-semibold text-emerald-400 block mb-1">
            Collected Revenue
          </span>
          <span className="text-xl font-bold text-emerald-400 font-mono">
            {formatBHD(totalCollected)}
          </span>
          <span className="text-[11px] text-slate-400 block mt-1">100% deposited</span>
        </div>

        <div className="p-4 rounded-2xl bg-slate-900 border border-slate-800">
          <span className="text-xs font-semibold text-sky-400 block mb-1">
            Pending Scheduled
          </span>
          <span className="text-xl font-bold text-sky-400 font-mono">{formatBHD(totalPending)}</span>
          <span className="text-[11px] text-slate-400 block mt-1">Awaiting due dates</span>
        </div>

        <div className="p-4 rounded-2xl bg-slate-900 border border-slate-800">
          <span className="text-xs font-semibold text-amber-400 block mb-1">
            Overdue Receivables
          </span>
          <span className="text-xl font-bold text-amber-400 font-mono">{formatBHD(totalOverdue)}</span>
          <span className="text-[11px] text-slate-400 block mt-1">Requires follow-up</span>
        </div>
      </div>

      {/* Filter and Search Bar */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-4 flex flex-col md:flex-row md:items-center justify-between gap-4">
        <div className="relative flex-1 max-w-md">
          <Search className="w-4 h-4 text-slate-400 absolute left-3.5 top-1/2 -translate-y-1/2" />
          <input
            type="text"
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
            placeholder="Search by invoice number, customer company, CR..."
            className="w-full bg-slate-800/80 border border-slate-700/80 rounded-xl pl-9 pr-4 py-2 text-xs text-white placeholder-slate-400 focus:outline-none focus:border-indigo-500"
          />
        </div>

        <div className="flex items-center space-x-2 text-xs">
          {['ALL', 'PAID', 'PENDING', 'OVERDUE'].map((st) => (
            <button
              key={st}
              onClick={() => setStatusFilter(st)}
              className={`px-3 py-1.5 rounded-lg font-medium transition-all ${
                statusFilter === st
                  ? 'bg-indigo-600 text-white shadow'
                  : 'bg-slate-800/60 text-slate-400 hover:text-slate-200'
              }`}
            >
              {st}
            </button>
          ))}
        </div>
      </div>

      {/* Invoices Table */}
      <div
        tabIndex={0}
        role="region"
        aria-label="SaaS Customer Billing Invoices Table"
        className="bg-slate-900 border border-slate-800 rounded-2xl overflow-x-auto shadow-sm"
      >
        <table className="w-full text-left text-xs border-collapse">
          <thead>
            <tr className="border-b border-slate-800 bg-slate-950/60 text-slate-400 font-semibold uppercase tracking-wider text-[11px]">
              <th className="py-3.5 px-4">Invoice #</th>
              <th className="py-3.5 px-4">Customer Organization</th>
              <th className="py-3.5 px-4">Subscription Plan</th>
              <th className="py-3.5 px-4">Status</th>
              <th className="py-3.5 px-4">Issue & Due Date</th>
              <th className="py-3.5 px-4 text-right">Gross Total (10% VAT)</th>
              <th className="py-3.5 px-4 text-right">Actions</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-800/60">
            {filteredInvoices.length === 0 ? (
              <tr>
                <td colSpan={7} className="text-center py-16 text-slate-400">
                  <div className="flex flex-col items-center justify-center space-y-2">
                    <div className="font-bold text-slate-300 text-sm">No Invoices Issued</div>
                    <div className="text-xs text-slate-500 max-w-sm">
                      Demo billing records have been cleared. Platform subscription tax invoices will generate when customer billing cycles trigger.
                    </div>
                  </div>
                </td>
              </tr>
            ) : (
              filteredInvoices.map((inv) => (
                <tr
                  key={inv.id}
                  className="hover:bg-slate-800/40 transition-colors group cursor-pointer"
                  onClick={() => setSelectedInvoiceForDetail(inv)}
                >
                  {/* Invoice # */}
                  <td className="py-3.5 px-4 font-mono font-bold text-white group-hover:text-indigo-400 transition-colors">
                    {inv.invoiceNumber}
                  </td>

                  {/* Customer */}
                  <td className="py-3.5 px-4">
                    <div className="font-semibold text-slate-200">{inv.tenantName}</div>
                    <div className="text-[11px] text-slate-400">CR: {inv.tenantCrNumber}</div>
                  </td>

                  {/* Plan */}
                  <td className="py-3.5 px-4 text-slate-300">
                    <div>{inv.planName}</div>
                    <div className="text-[10px] text-slate-400">{inv.billingCycle}</div>
                  </td>

                  {/* Status */}
                  <td className="py-3.5 px-4">
                    <span
                      className={`inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold uppercase tracking-wider ${getStatusBadgeClass(
                        inv.status
                      )}`}
                    >
                      {inv.status}
                    </span>
                  </td>

                  {/* Dates */}
                  <td className="py-3.5 px-4">
                    <div className="text-slate-300">Due: {formatDate(inv.dueDate)}</div>
                    <div className="text-[10px] text-slate-400">Issued: {formatDate(inv.issueDate)}</div>
                  </td>

                  {/* Total */}
                  <td className="py-3.5 px-4 text-right">
                    <div className="font-bold text-white font-mono text-sm">
                      {formatBHD(inv.totalBHD)}
                    </div>
                    <div className="text-[10px] text-slate-400">
                      VAT: {formatBHD(inv.vatAmountBHD)}
                    </div>
                  </td>

                  {/* Actions */}
                  <td className="py-3.5 px-4 text-right">
                    <div className="flex items-center justify-end space-x-1.5">
                      <button
                        onClick={(e) => {
                          e.stopPropagation();
                          setSelectedInvoiceForDetail(inv);
                        }}
                        className="px-2.5 py-1 rounded-lg text-xs font-semibold bg-slate-800 hover:bg-slate-700 text-slate-300 border border-slate-700 transition-all flex items-center space-x-1"
                      >
                        <Eye className="w-3 h-3" />
                        <span>Inspect</span>
                      </button>

                      {inv.status !== 'PAID' && (
                        <button
                          onClick={(e) => {
                            e.stopPropagation();
                            setSelectedInvoiceForPay(inv);
                          }}
                          className="px-2.5 py-1 rounded-lg text-xs font-semibold bg-emerald-600 hover:bg-emerald-500 text-white shadow-sm transition-all"
                        >
                          Mark Paid
                        </button>
                      )}
                    </div>
                  </td>
                </tr>
              ))
            )}
          </tbody>
        </table>
      </div>

      {/* Invoice Detail Modal */}
      {selectedInvoiceForDetail && (
        <InvoiceDetailModal
          invoice={selectedInvoiceForDetail}
          onClose={() => setSelectedInvoiceForDetail(null)}
          onMarkPaid={() => {
            setSelectedInvoiceForPay(selectedInvoiceForDetail);
            setSelectedInvoiceForDetail(null);
          }}
        />
      )}

      {/* Record Payment Modal */}
      {selectedInvoiceForPay && (
        <RecordPaymentModal
          invoice={selectedInvoiceForPay}
          onClose={() => setSelectedInvoiceForPay(null)}
        />
      )}
    </div>
  );
};
