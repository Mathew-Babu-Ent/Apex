import React from 'react';
import { X, Printer, CheckCircle2 } from 'lucide-react';
import { SaaSInvoice } from '../../types/invoice';
import { formatBHD, formatDate, getStatusBadgeClass } from '../../utils/formatters';

interface InvoiceDetailModalProps {
  invoice: SaaSInvoice;
  onClose: () => void;
  onMarkPaid?: () => void;
}

export const InvoiceDetailModal: React.FC<InvoiceDetailModalProps> = ({
  invoice,
  onClose,
  onMarkPaid,
}) => {
  const handlePrint = () => {
    window.print();
  };

  return (
    <div className="fixed inset-0 z-50 bg-black/75 backdrop-blur-sm flex items-center justify-center p-4">
      <div className="bg-slate-900 border border-slate-800 rounded-2xl max-w-2xl w-full p-6 shadow-2xl animate-in fade-in zoom-in-95 max-h-[92vh] overflow-y-auto">
        {/* Top actions */}
        <div className="flex items-center justify-between pb-4 border-b border-slate-800">
          <div className="flex items-center space-x-2">
            <span
              className={`px-2.5 py-0.5 rounded-full text-[10px] font-bold uppercase tracking-wider ${getStatusBadgeClass(
                invoice.status
              )}`}
            >
              {invoice.status}
            </span>
            <span className="text-xs text-slate-400 font-mono font-medium">
              {invoice.invoiceNumber}
            </span>
          </div>

          <div className="flex items-center space-x-2">
            <button
              onClick={handlePrint}
              className="flex items-center space-x-1.5 px-3 py-1.5 rounded-xl bg-slate-800 hover:bg-slate-700 text-slate-300 hover:text-white border border-slate-700 text-xs font-semibold transition-all"
            >
              <Printer className="w-3.5 h-3.5" />
              <span>Print Tax Invoice</span>
            </button>
            <button
              onClick={onClose}
              className="p-1 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800"
            >
              <X className="w-5 h-5" />
            </button>
          </div>
        </div>

        {/* Bahrain B2B Tax Invoice Body */}
        <div className="mt-6 p-6 rounded-2xl bg-slate-950 border border-slate-800 text-xs text-slate-300 space-y-6">
          {/* Header */}
          <div className="flex justify-between items-start border-b border-slate-800 pb-5">
            <div>
              <div className="flex items-center space-x-2">
                <span className="text-lg font-black text-white tracking-tight">Apex Cloud Technologies</span>
                <span className="text-[10px] font-bold px-1.5 py-0.5 rounded bg-indigo-500/20 text-indigo-400 border border-indigo-500/30">
                  SAAS VENDOR
                </span>
              </div>
              <div className="text-slate-400 text-[11px] mt-1 space-y-0.5">
                <div>Kingdom of Bahrain &bull; Manama Financial Harbour</div>
                <div>Commercial Registration: <span className="text-slate-200 font-mono">CR-94812-1</span></div>
                <div>NBR VAT Registration: <span className="text-slate-200 font-mono">200018492000003</span></div>
              </div>
            </div>

            <div className="text-right">
              <div className="text-sm font-bold text-white uppercase tracking-wider">
                Tax Invoice / فاتورة ضريبية
              </div>
              <div className="text-indigo-400 font-mono font-bold mt-1">
                {invoice.invoiceNumber}
              </div>
              <div className="text-slate-400 text-[11px] mt-1">
                Issue Date: {formatDate(invoice.issueDate)}
              </div>
              <div className="text-slate-400 text-[11px]">
                Due Date: {formatDate(invoice.dueDate)}
              </div>
            </div>
          </div>

          {/* Billed To */}
          <div className="p-3.5 rounded-xl bg-slate-900/60 border border-slate-800/80">
            <span className="text-[10px] uppercase font-bold text-slate-400 block mb-1">
              Customer Organization (Tenant)
            </span>
            <div className="font-bold text-white text-sm">{invoice.tenantName}</div>
            <div className="text-slate-400 text-[11px] mt-1 flex flex-wrap gap-x-4 gap-y-0.5">
              <span>Customer CR: <strong className="text-slate-200 font-mono">{invoice.tenantCrNumber}</strong></span>
              <span>Customer VAT: <strong className="text-slate-200 font-mono">{invoice.tenantVatNumber}</strong></span>
            </div>
          </div>

          {/* Line Items */}
          <div>
            <table className="w-full text-left text-xs border-collapse">
              <thead>
                <tr className="border-b border-slate-800 text-slate-400 text-[10px] font-semibold uppercase tracking-wider">
                  <th className="py-2">Description</th>
                  <th className="py-2 text-center">Qty</th>
                  <th className="py-2 text-right">Unit Price</th>
                  <th className="py-2 text-right">Amount (BHD)</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-800/60 font-medium">
                {invoice.items.map((item, idx) => (
                  <tr key={idx}>
                    <td className="py-2.5 text-white">{item.description}</td>
                    <td className="py-2.5 text-center text-slate-400">{item.quantity}</td>
                    <td className="py-2.5 text-right font-mono text-slate-300">
                      {formatBHD(item.unitPriceBHD)}
                    </td>
                    <td className="py-2.5 text-right font-mono text-white">
                      {formatBHD(item.totalBHD)}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          {/* Subtotals & 10% VAT */}
          <div className="border-t border-slate-800 pt-3 space-y-1.5 text-right">
            <div className="flex justify-between text-slate-400">
              <span>Taxable Subtotal:</span>
              <span className="font-mono text-slate-200">{formatBHD(invoice.subtotalBHD)}</span>
            </div>
            <div className="flex justify-between text-slate-400">
              <span>Bahrain NBR 10% VAT:</span>
              <span className="font-mono text-slate-200">{formatBHD(invoice.vatAmountBHD)}</span>
            </div>
            <div className="flex justify-between text-sm font-bold text-white pt-2 border-t border-slate-800">
              <span>Total Gross (BHD):</span>
              <span className="font-mono text-indigo-400 text-base">{formatBHD(invoice.totalBHD)}</span>
            </div>
          </div>

          {/* Payment Notes & Gateway Ref */}
          {invoice.paidAt && (
            <div className="p-3 rounded-xl bg-emerald-500/10 border border-emerald-500/30 flex items-center justify-between">
              <div>
                <span className="text-[10px] uppercase font-bold text-emerald-400 block">
                  Payment Confirmed
                </span>
                <span className="text-slate-200 text-xs">
                  Paid via {invoice.paymentMethod?.replace('_', ' ')} &bull; Ref: {invoice.paymentReference}
                </span>
              </div>
              <span className="text-[11px] text-slate-400">{formatDate(invoice.paidAt)}</span>
            </div>
          )}

          {invoice.notes && (
            <div className="text-[11px] text-slate-400 italic">
              Note: {invoice.notes}
            </div>
          )}
        </div>

        {/* Modal Bottom Actions */}
        <div className="mt-6 flex items-center justify-between">
          <div className="text-xs text-slate-400">
            Bahrain E-Invoicing Compliant &bull; VAT Decree Law No. 48 of 2018
          </div>

          <div className="flex items-center space-x-2">
            {invoice.status !== 'PAID' && onMarkPaid && (
              <button
                onClick={onMarkPaid}
                className="px-4 py-2 rounded-xl text-xs font-semibold bg-emerald-600 hover:bg-emerald-500 text-white shadow-md shadow-emerald-600/20 transition-all flex items-center space-x-1.5"
              >
                <CheckCircle2 className="w-3.5 h-3.5" />
                <span>Mark as Paid</span>
              </button>
            )}
            <button
              onClick={onClose}
              className="px-4 py-2 rounded-xl text-xs font-semibold text-slate-400 hover:text-white hover:bg-slate-800"
            >
              Close
            </button>
          </div>
        </div>
      </div>
    </div>
  );
};
