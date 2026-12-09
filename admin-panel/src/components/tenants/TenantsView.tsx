import React, { useEffect, useState } from 'react';
import {
  Search,
  Users,
  Store,
  Monitor,
  Plus,
  Download,
  Eye,
  Inbox,
  Check,
  XCircle,
} from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { Tenant } from '../../types/tenant';
import { formatBHD, getStatusBadgeClass } from '../../utils/formatters';
import { ApiService, OnboardingRequestRecord } from '../../services/apiService';
import { TenantDetailDrawer } from './TenantDetailDrawer';
import { AddTenantModal } from './AddTenantModal';
import { ChangePlanModal } from '../subscriptions/ChangePlanModal';
import { ExtendTrialModal } from '../subscriptions/ExtendTrialModal';

interface TenantsViewProps {
  isAddModalOpen?: boolean;
  setIsAddModalOpen?: (open: boolean) => void;
}

export const TenantsView: React.FC<TenantsViewProps> = ({
  isAddModalOpen = false,
  setIsAddModalOpen,
}) => {
  const { tenants, apiMode, showToast } = useAdmin();

  const [searchTerm, setSearchTerm] = useState('');
  const [statusFilter, setStatusFilter] = useState('ALL');
  const [categoryFilter, setCategoryFilter] = useState('ALL');
  const [pendingRequests, setPendingRequests] = useState<OnboardingRequestRecord[]>([]);
  const [selectedRequestForProvision, setSelectedRequestForProvision] =
    useState<OnboardingRequestRecord | null>(null);

  const loadRequests = async () => {
    const all = await ApiService.fetchOnboardingRequests();
    setPendingRequests(all.filter((r) => r.status === 'PENDING'));
  };

  useEffect(() => {
    if (apiMode === 'LIVE_BACKEND') {
      loadRequests();
    }
  }, [apiMode]);

  // Modals & Drawer
  const [selectedTenantForDetail, setSelectedTenantForDetail] = useState<Tenant | null>(null);
  const [selectedTenantForPlan, setSelectedTenantForPlan] = useState<Tenant | null>(null);
  const [selectedTenantForTrial, setSelectedTenantForTrial] = useState<Tenant | null>(null);
  const [localAddModal, setLocalAddModal] = useState(false);

  const showAddModal = isAddModalOpen || localAddModal;
  const setAddModal = setIsAddModalOpen || setLocalAddModal;

  const filteredTenants = tenants.filter((t) => {
    const matchesSearch =
      t.name.toLowerCase().includes(searchTerm.toLowerCase()) ||
      t.crNumber.toLowerCase().includes(searchTerm.toLowerCase()) ||
      t.email.toLowerCase().includes(searchTerm.toLowerCase()) ||
      t.city.toLowerCase().includes(searchTerm.toLowerCase());

    const matchesStatus = statusFilter === 'ALL' || t.status === statusFilter;
    const matchesCat = categoryFilter === 'ALL' || t.businessType === categoryFilter;

    return matchesSearch && matchesStatus && matchesCat;
  });

  const handleExportCSV = () => {
    const headers = ['ID', 'Name', 'CR Number', 'VAT Number', 'Plan', 'Status', 'Billing Cycle', 'Email', 'Phone', 'City'];
    const rows = filteredTenants.map((t) => [
      t.id,
      `"${t.name}"`,
      t.crNumber,
      t.vatNumber,
      `"${t.planName}"`,
      t.status,
      t.billingCycle,
      t.email,
      t.phone,
      t.city,
    ]);

    const csvContent = [headers.join(','), ...rows.map((r) => r.join(','))].join('\n');
    const blob = new Blob([csvContent], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.setAttribute('download', `apex_tenants_export_${new Date().toISOString().slice(0, 10)}.csv`);
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
    showToast('Customer accounts exported to CSV', 'success');
  };

  return (
    <div className="space-y-6">
      {/* Pending Website Onboarding Requests */}
      {pendingRequests.length > 0 && (
        <div className="bg-indigo-950/30 border border-indigo-500/40 rounded-2xl p-4 space-y-3">
          <div className="flex items-center justify-between">
            <div className="flex items-center space-x-2 text-indigo-300 font-bold text-xs uppercase tracking-wider">
              <Inbox className="w-4 h-4" />
              <span>Pending Website Onboarding Requests ({pendingRequests.length})</span>
            </div>
          </div>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
            {pendingRequests.map((req) => (
              <div
                key={req.id}
                className="bg-slate-900/90 border border-slate-800 rounded-xl p-3 flex flex-col justify-between gap-3 text-xs"
              >
                <div className="space-y-1">
                  <div className="flex items-center justify-between gap-2">
                    <span className="font-bold text-white">{req.companyName}</span>
                    <span className="font-mono text-[11px] px-2 py-0.5 rounded-full bg-indigo-500/20 text-indigo-300">
                      {req.referenceCode}
                    </span>
                  </div>
                  <div className="text-slate-300">
                    {req.contactName} &bull; {req.email} &bull; {req.phone}
                  </div>
                  <div className="text-slate-400 text-[11px]">
                    Plan: <strong className="text-slate-200">{req.planId.replace('plan_', '').toUpperCase()}</strong> ({req.billingCycle})
                    {req.crNumber ? ` • CR: ${req.crNumber}` : ''}
                  </div>
                </div>
                <div className="flex items-center justify-end gap-2">
                  <button
                    type="button"
                    onClick={async () => {
                      const ok = await ApiService.updateOnboardingRequestStatus(req.id, 'REJECTED');
                      if (ok) {
                        showToast(`Rejected ${req.companyName}`, 'info');
                        loadRequests();
                      }
                    }}
                    className="px-3 py-1.5 rounded-lg text-[11px] font-semibold text-slate-300 hover:text-white hover:bg-slate-800 flex items-center space-x-1"
                  >
                    <XCircle className="w-3.5 h-3.5" />
                    <span>Reject</span>
                  </button>
                  <button
                    type="button"
                    onClick={() => {
                      setSelectedRequestForProvision(req);
                      setAddModal(true);
                    }}
                    className="px-3 py-1.5 rounded-lg text-[11px] font-semibold bg-indigo-600 hover:bg-indigo-500 text-white flex items-center space-x-1"
                  >
                    <Check className="w-3.5 h-3.5" />
                    <span>Approve &amp; Provision</span>
                  </button>
                </div>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* Top Filter and Actions Bar */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-4 flex flex-col md:flex-row md:items-center justify-between gap-4">
        {/* Search Input */}
        <div className="relative flex-1 max-w-md">
          <Search className="w-4 h-4 text-slate-400 absolute left-3.5 top-1/2 -translate-y-1/2" />
          <input
            type="text"
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
            placeholder="Search by name, CR number, city, or owner email..."
            className="w-full bg-slate-800/80 border border-slate-700/80 rounded-xl pl-9 pr-4 py-2 text-xs text-white placeholder-slate-400 focus:outline-none focus:border-indigo-500"
          />
        </div>

        {/* Filters */}
        <div className="flex flex-wrap items-center gap-2 text-xs">
          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="bg-slate-800 border border-slate-700 rounded-xl px-3 py-1.5 text-slate-200 focus:outline-none"
          >
            <option value="ALL">All Account Status</option>
            <option value="ACTIVE">Active</option>
            <option value="TRIAL">Trial</option>
            <option value="PAST_DUE">Past Due</option>
            <option value="SUSPENDED">Suspended</option>
          </select>

          <select
            value={categoryFilter}
            onChange={(e) => setCategoryFilter(e.target.value)}
            className="bg-slate-800 border border-slate-700 rounded-xl px-3 py-1.5 text-slate-200 focus:outline-none"
          >
            <option value="ALL">All Industries</option>
            <option value="SUPERMARKET">Supermarket</option>
            <option value="RESTAURANT">Restaurant / Cafe</option>
            <option value="RETAIL">Retail / Boutique</option>
            <option value="PHARMACY">Pharmacy / Health</option>
            <option value="SERVICES">Automotive & Services</option>
          </select>

          <button
            onClick={handleExportCSV}
            title="Export filtered customer list as CSV"
            className="flex items-center space-x-1.5 px-3 py-1.5 rounded-xl bg-slate-800 text-slate-300 hover:text-white hover:bg-slate-700/80 border border-slate-700 transition-all font-medium"
          >
            <Download className="w-3.5 h-3.5" />
            <span>Export CSV</span>
          </button>

          <button
            onClick={() => setAddModal(true)}
            className="flex items-center space-x-1.5 px-3 py-1.5 rounded-xl bg-indigo-600 hover:bg-indigo-500 text-white font-semibold shadow-md shadow-indigo-600/20 transition-all"
          >
            <Plus className="w-3.5 h-3.5" />
            <span>Provision Customer</span>
          </button>
        </div>
      </div>

      {/* Tenants Table conforming to responsive-table guide */}
      <div
        tabIndex={0}
        role="region"
        aria-label="Customer Business Directory"
        className="bg-slate-900 border border-slate-800 rounded-2xl overflow-x-auto shadow-sm"
      >
        <table className="w-full text-left text-xs border-collapse">
          <thead>
            <tr className="border-b border-slate-800 bg-slate-950/60 text-slate-400 font-semibold uppercase tracking-wider text-[11px]">
              <th className="py-3.5 px-4">Business / Legal Name</th>
              <th className="py-3.5 px-4">Commercial Reg (CR)</th>
              <th className="py-3.5 px-4">SaaS Plan</th>
              <th className="py-3.5 px-4">Status</th>
              <th className="py-3.5 px-4">Hardware & Terminals</th>
              <th className="py-3.5 px-4">Owner & Contact</th>
              <th className="py-3.5 px-4 text-right">Inspect</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-800/60">
            {filteredTenants.length === 0 ? (
              <tr>
                <td colSpan={7} className="text-center py-16 text-slate-400">
                  <div className="flex flex-col items-center justify-center space-y-3">
                    <div className="w-12 h-12 rounded-2xl bg-slate-800/80 border border-slate-700/60 flex items-center justify-center">
                      <Users className="w-6 h-6 text-slate-500" />
                    </div>
                    <div>
                      <div className="font-bold text-slate-300 text-sm">No Customer Organizations Registered</div>
                      <div className="text-xs text-slate-500 mt-1 max-w-sm">
                        All demo customer data has been cleared. Onboard your first live business customer or register a merchant to see their subscription status here.
                      </div>
                    </div>
                    <button
                      onClick={() => setAddModal(true)}
                      className="px-4 py-2 rounded-xl text-xs font-semibold bg-indigo-600 hover:bg-indigo-500 text-white shadow-md shadow-indigo-600/20 transition-all"
                    >
                      + Provision First Customer
                    </button>
                  </div>
                </td>
              </tr>
            ) : (
              filteredTenants.map((t) => (
                <tr
                  key={t.id}
                  onClick={() => setSelectedTenantForDetail(t)}
                  className="hover:bg-slate-800/40 cursor-pointer transition-colors group"
                >
                  {/* Business Name */}
                  <td className="py-3.5 px-4">
                    <div className="flex items-center space-x-3">
                      <div className="w-8 h-8 rounded-xl bg-slate-800 border border-slate-700 flex items-center justify-center font-bold text-slate-300 shrink-0 group-hover:border-indigo-500 group-hover:text-indigo-400 transition-colors">
                        {t.name.substring(0, 2).toUpperCase()}
                      </div>
                      <div>
                        <div className="font-bold text-white text-sm group-hover:text-indigo-400 transition-colors">
                          {t.name}
                        </div>
                        <div className="text-[11px] text-slate-400">
                          {t.businessType} &bull; {t.city}, Bahrain
                        </div>
                      </div>
                    </div>
                  </td>

                  {/* CR */}
                  <td className="py-3.5 px-4 font-mono text-slate-300">
                    <div>{t.crNumber}</div>
                    <div className="text-[10px] text-slate-400">VAT: {t.vatNumber}</div>
                  </td>

                  {/* SaaS Plan */}
                  <td className="py-3.5 px-4">
                    <div className="font-semibold text-slate-200">{t.planName}</div>
                    <div className="text-[11px] text-slate-400 font-medium">
                      {t.billingCycle === 'ANNUAL' ? 'Annual Cycle' : 'Monthly Cycle'}
                    </div>
                  </td>

                  {/* Status */}
                  <td className="py-3.5 px-4">
                    <span
                      className={`inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold uppercase tracking-wider ${getStatusBadgeClass(
                        t.status
                      )}`}
                    >
                      {t.status.replace('_', ' ')}
                    </span>
                  </td>

                  {/* Quotas & Terminals */}
                  <td className="py-3.5 px-4">
                    <div className="flex items-center space-x-3 text-slate-300">
                      <div className="flex items-center space-x-1" title="Connected POS Terminals">
                        <Monitor className="w-3.5 h-3.5 text-emerald-400" />
                        <span className="font-semibold">{t.usage.currentPosRegisters}</span>
                      </div>
                      <div className="flex items-center space-x-1" title="Active Staff Users">
                        <Users className="w-3.5 h-3.5 text-indigo-400" />
                        <span className="font-semibold">{t.usage.currentUsers}</span>
                      </div>
                      <div className="flex items-center space-x-1" title="Physical Branches">
                        <Store className="w-3.5 h-3.5 text-cyan-400" />
                        <span className="font-semibold">{t.usage.currentBranches}</span>
                      </div>
                    </div>
                    <div className="text-[10px] text-slate-400 mt-0.5">
                      Vol: {formatBHD(t.usage.monthlyVolumeBHD)}
                    </div>
                  </td>

                  {/* Contact */}
                  <td className="py-3.5 px-4">
                    <div className="font-medium text-slate-200">{t.contactPerson}</div>
                    <div className="text-[11px] text-slate-400">{t.email}</div>
                  </td>

                  {/* Inspect Button */}
                  <td className="py-3.5 px-4 text-right">
                    <button
                      onClick={(e) => {
                        e.stopPropagation();
                        setSelectedTenantForDetail(t);
                      }}
                      className="p-1.5 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800 transition-colors"
                    >
                      <Eye className="w-4 h-4" />
                    </button>
                  </td>
                </tr>
              ))
            )}
          </tbody>
        </table>
      </div>

      {/* Add Tenant Modal */}
      {showAddModal && (
        <AddTenantModal
          initialRequest={selectedRequestForProvision}
          onProvisioned={loadRequests}
          onClose={() => {
            setAddModal(false);
            setSelectedRequestForProvision(null);
          }}
        />
      )}

      {/* Tenant Detail Drawer */}
      {selectedTenantForDetail && (
        <TenantDetailDrawer
          tenant={selectedTenantForDetail}
          onClose={() => setSelectedTenantForDetail(null)}
          onChangePlan={() => {
            setSelectedTenantForPlan(selectedTenantForDetail);
          }}
          onExtendTrial={() => {
            setSelectedTenantForTrial(selectedTenantForDetail);
          }}
        />
      )}

      {/* Change Plan Modal */}
      {selectedTenantForPlan && (
        <ChangePlanModal
          tenant={selectedTenantForPlan}
          onClose={() => setSelectedTenantForPlan(null)}
        />
      )}

      {/* Extend Trial Modal */}
      {selectedTenantForTrial && (
        <ExtendTrialModal
          tenant={selectedTenantForTrial}
          onClose={() => setSelectedTenantForTrial(null)}
        />
      )}
    </div>
  );
};
