import React, { useState } from 'react';
import { X, ArrowRight, CheckCircle2, Copy } from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { Tenant, BillingCycle } from '../../types/tenant';
import { formatBHD } from '../../utils/formatters';
import { ApiService, OnboardingRequestRecord } from '../../services/apiService';

interface AddTenantModalProps {
  onClose: () => void;
  initialRequest?: OnboardingRequestRecord | null;
  onProvisioned?: () => void;
}

export const AddTenantModal: React.FC<AddTenantModalProps> = ({
  onClose,
  initialRequest = null,
  onProvisioned,
}) => {
  const { plans, addTenant, apiMode, showToast, refreshHealthCheck } = useAdmin();

  const [name, setName] = useState(initialRequest?.companyName || '');
  const [legalName] = useState('');
  const [crNumber, setCrNumber] = useState(initialRequest?.crNumber || '');
  const [vatNumber, setVatNumber] = useState(initialRequest?.vatNumber || '');
  const [businessType, setBusinessType] = useState<Tenant['businessType']>('RETAIL');
  const [contactPerson, setContactPerson] = useState(initialRequest?.contactName || '');
  const [email, setEmail] = useState(initialRequest?.email || '');
  const [phone, setPhone] = useState(initialRequest?.phone || '');
  const [address] = useState('Al Seef District, Building 104');
  const [city] = useState('Manama');
  const [planId, setPlanId] = useState<string>(
    initialRequest?.planId || plans[1]?.id || plans[0]?.id || 'plan_growth'
  );
  const [billingCycle, setBillingCycle] = useState<BillingCycle>(
    initialRequest?.billingCycle || 'MONTHLY'
  );
  const [startWithTrial, setStartWithTrial] = useState(false);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [submitError, setSubmitError] = useState<string | null>(null);
  const [provisionedInvite, setProvisionedInvite] = useState<{
    companyName: string;
    email: string;
    token: string;
    expiresAt: string;
  } | null>(null);
  const [copiedToken, setCopiedToken] = useState(false);

  const selectedPlan = plans.find((p) => p.id === planId) || plans[0];

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!name || !email || !crNumber) return;
    setSubmitError(null);

    if (apiMode === 'LIVE_BACKEND') {
      setIsSubmitting(true);
      const normalizedPlanId =
        planId === 'plan_starter' || planId === 'plan_enterprise' ? planId : 'plan_growth';
      const result = await ApiService.provisionTenant({
        companyName: name.trim(),
        legalName: legalName || `${name.trim()} W.L.L.`,
        crNumber: crNumber.trim(),
        vatNumber: vatNumber.trim() || undefined,
        address,
        ownerEmail: email.trim().toLowerCase(),
        planId: normalizedPlanId,
        billingCycle,
        status: startWithTrial ? 'TRIAL' : 'ACTIVE',
        onboardingRequestId: initialRequest?.id,
      });
      setIsSubmitting(false);

      if (!result.success || !result.invitation) {
        setSubmitError(result.error || 'Failed to provision tenant on backend.');
        return;
      }

      setProvisionedInvite({
        companyName: result.company?.name || name.trim(),
        email: result.invitation.email,
        token: result.invitation.token,
        expiresAt: result.invitation.expiresAt,
      });
      showToast(`Provisioned ${name.trim()} & generated activation code`, 'success');
      onProvisioned?.();
      await refreshHealthCheck();
      return;
    }

    const startedAt = new Date().toISOString();
    const renewsAt = new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString();
    const trialExpiry = startWithTrial
      ? new Date(Date.now() + 14 * 24 * 60 * 60 * 1000).toISOString()
      : undefined;

    addTenant({
      name,
      legalName: legalName || `${name} W.L.L.`,
      crNumber,
      vatNumber: vatNumber || '200000000000002',
      businessType,
      contactPerson: contactPerson || 'Authorized Representative',
      email,
      phone: phone || '+973 1700 0000',
      address,
      city,
      country: 'Bahrain',
      currency: 'BHD',
      status: startWithTrial ? 'TRIAL' : 'ACTIVE',
      planId: selectedPlan.id,
      planName: selectedPlan.name,
      billingCycle,
      subscriptionStartedAt: startedAt,
      subscriptionRenewsAt: renewsAt,
      trialExpiresAt: trialExpiry,
      autoRenew: true,
      limits: selectedPlan.limits,
      featureFlags: selectedPlan.features,
    });

    onClose();
  };

  if (provisionedInvite) {
    return (
      <div className="fixed inset-0 z-50 bg-black/75 backdrop-blur-sm flex items-center justify-center p-4">
        <div className="bg-slate-900 border border-slate-800 rounded-2xl max-w-lg w-full p-6 shadow-2xl space-y-4">
          <div className="flex items-center space-x-3 text-emerald-400">
            <CheckCircle2 className="w-6 h-6 shrink-0" />
            <div>
              <h3 className="text-base font-bold text-white">Workspace Provisioned!</h3>
              <p className="text-xs text-slate-400">
                Send this activation code to <strong>{provisionedInvite.email}</strong> so they can set their password in Apex (&ldquo;Accept Invite&rdquo; tab).
              </p>
            </div>
          </div>

          <div className="bg-slate-950 border border-slate-800 rounded-xl p-3 space-y-2">
            <div className="text-[11px] uppercase tracking-wider text-slate-400 font-semibold">
              Single-Use Activation Code (expires in 7 days)
            </div>
            <div className="font-mono text-xs text-emerald-300 break-all select-all">
              {provisionedInvite.token}
            </div>
          </div>

          <div className="flex items-center justify-end space-x-2 pt-2">
            <button
              type="button"
              onClick={() => {
                navigator.clipboard?.writeText(provisionedInvite.token);
                setCopiedToken(true);
                setTimeout(() => setCopiedToken(false), 2000);
              }}
              className="px-4 py-2 rounded-xl text-xs font-semibold bg-slate-800 hover:bg-slate-700 text-white flex items-center space-x-1.5"
            >
              <Copy className="w-3.5 h-3.5" />
              <span>{copiedToken ? 'Copied!' : 'Copy Activation Code'}</span>
            </button>
            <button
              type="button"
              onClick={onClose}
              className="px-4 py-2 rounded-xl text-xs font-semibold bg-indigo-600 hover:bg-indigo-500 text-white"
            >
              Done
            </button>
          </div>
        </div>
      </div>
    );
  }

  return (
    <div className="fixed inset-0 z-50 bg-black/75 backdrop-blur-sm flex items-center justify-center p-4">
      <div className="bg-slate-900 border border-slate-800 rounded-2xl max-w-2xl w-full p-6 shadow-2xl animate-in fade-in zoom-in-95 max-h-[90vh] overflow-y-auto">
        <div className="flex items-center justify-between pb-4 border-b border-slate-800">
          <div>
            <h3 className="text-base font-bold text-white">
              Provision New Customer Account (Tenant)
            </h3>
            <p className="text-xs text-slate-400 mt-0.5">
              Create a new Bahrain business organization and issue owner subscription
            </p>
          </div>
          <button
            onClick={onClose}
            className="p-1 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="mt-5 space-y-4 text-xs">
          {/* Row 1: Company Names */}
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Trading Name *
              </label>
              <input
                type="text"
                required
                value={name}
                onChange={(e) => setName(e.target.value)}
                placeholder="e.g. Dana Gourmet Cafe"
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white placeholder-slate-400 focus:outline-none focus:border-indigo-500"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Commercial Registration (CR) # *
              </label>
              <input
                type="text"
                required
                value={crNumber}
                onChange={(e) => setCrNumber(e.target.value)}
                placeholder="e.g. CR-110293-1"
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white placeholder-slate-400 focus:outline-none focus:border-indigo-500"
              />
            </div>
          </div>

          {/* Row 2: Tax & Category */}
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Bahrain NBR VAT Account Number
              </label>
              <input
                type="text"
                value={vatNumber}
                onChange={(e) => setVatNumber(e.target.value)}
                placeholder="e.g. 200088910200002"
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white placeholder-slate-400 focus:outline-none focus:border-indigo-500"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Industry / Category
              </label>
              <select
                value={businessType}
                onChange={(e) => setBusinessType(e.target.value as any)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none focus:border-indigo-500"
              >
                <option value="RETAIL">Retail & Boutique</option>
                <option value="SUPERMARKET">Supermarket & Grocery</option>
                <option value="RESTAURANT">Cafe & Restaurant</option>
                <option value="PHARMACY">Pharmacy & Clinic</option>
                <option value="SERVICES">Automotive & Services</option>
                <option value="TECH">Technology & Consulting</option>
              </select>
            </div>
          </div>

          {/* Row 3: Owner Contacts */}
          <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Primary Contact Person
              </label>
              <input
                type="text"
                value={contactPerson}
                onChange={(e) => setContactPerson(e.target.value)}
                placeholder="e.g. Ali Al-Mannai"
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white placeholder-slate-400 focus:outline-none focus:border-indigo-500"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Owner Email *
              </label>
              <input
                type="email"
                required
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                placeholder="owner@danacafe.bh"
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white placeholder-slate-400 focus:outline-none focus:border-indigo-500"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Contact Phone
              </label>
              <input
                type="text"
                value={phone}
                onChange={(e) => setPhone(e.target.value)}
                placeholder="+973 3900 1122"
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white placeholder-slate-400 focus:outline-none focus:border-indigo-500"
              />
            </div>
          </div>

          {/* SaaS Plan & Billing Term Selection */}
          <div className="p-4 rounded-xl bg-slate-800/40 border border-slate-700/60 space-y-3">
            <div className="font-semibold text-slate-200">Select Subscription Plan</div>
            <div className="grid grid-cols-1 md:grid-cols-3 gap-3">
              {plans.map((p) => (
                <div
                  key={p.id}
                  onClick={() => setPlanId(p.id)}
                  className={`p-3 rounded-xl border cursor-pointer transition-all ${
                    planId === p.id
                      ? 'bg-indigo-600/20 border-indigo-500 shadow-sm'
                      : 'bg-slate-800 border-slate-700 hover:border-slate-600'
                  }`}
                >
                  <div className="font-bold text-white text-xs">{p.name}</div>
                  <div className="text-slate-300 font-extrabold text-sm mt-1">
                    {formatBHD(p.priceMonthlyBHD)}/mo
                  </div>
                </div>
              ))}
            </div>

            <div className="flex items-center justify-between pt-2">
              <div className="flex items-center space-x-2">
                <input
                  type="checkbox"
                  id="trialCheckbox"
                  checked={startWithTrial}
                  onChange={(e) => setStartWithTrial(e.target.checked)}
                  className="rounded bg-slate-900 border-slate-700 text-indigo-600 focus:ring-0"
                />
                <label htmlFor="trialCheckbox" className="text-slate-300 font-medium cursor-pointer">
                  Start with 14-Day Free Evaluation Trial
                </label>
              </div>

              <div className="flex items-center space-x-2">
                <span className="text-slate-400 font-medium">Cycle:</span>
                <select
                  value={billingCycle}
                  onChange={(e) => setBillingCycle(e.target.value as any)}
                  className="bg-slate-900 border border-slate-700 rounded-lg px-2.5 py-1 text-slate-200 focus:outline-none"
                >
                  <option value="MONTHLY">Monthly</option>
                  <option value="ANNUAL">Annual (17% off)</option>
                </select>
              </div>
            </div>
          </div>

          {submitError && (
            <div className="p-3 rounded-xl bg-rose-950/60 border border-rose-800 text-rose-200 text-xs">
              {submitError}
            </div>
          )}

          {/* Footer Actions */}
          <div className="pt-4 border-t border-slate-800 flex items-center justify-end space-x-3">
            <button
              type="button"
              onClick={onClose}
              className="px-4 py-2 rounded-xl text-xs font-semibold text-slate-400 hover:text-white hover:bg-slate-800"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={isSubmitting}
              className="px-5 py-2 rounded-xl text-xs font-semibold bg-indigo-600 hover:bg-indigo-500 disabled:opacity-60 text-white shadow-lg shadow-indigo-600/20 flex items-center space-x-1.5"
            >
              <span>{isSubmitting ? 'Provisioning...' : 'Provision & Grant Access'}</span>
              <ArrowRight className="w-3.5 h-3.5" />
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};
