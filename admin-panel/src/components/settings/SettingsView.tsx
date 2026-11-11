import React, { useState } from 'react';
import {
  Server,
  RefreshCcw,
  Save,
  Building2,
  Trash2,
  ShieldCheck,
  KeyRound,
} from 'lucide-react';
import { useAdmin } from '../../context/AdminContext';
import { ApiService } from '../../services/apiService';

export const SettingsView: React.FC = () => {
  const {
    backendUrl,
    setBackendUrl,
    adminApiKey,
    setAdminApiKey,
    adminUser,
    setAdminMfaEnabled,
    apiMode,
    setApiMode,
    backendStatus,
    refreshHealthCheck,
    resetToDefaults,
    purgeDemoData,
    showToast,
  } = useAdmin();

  const [inputUrl, setInputUrl] = useState(backendUrl);
  const [inputApiKey, setInputApiKey] = useState(adminApiKey);
  const [platformName, setPlatformName] = useState('Apex Cloud Technologies W.L.L.');
  const [crNumber, setCrNumber] = useState('CR-94812-1');
  const [vatNumber, setVatNumber] = useState('200018492000003');
  const [vatRate, setVatRate] = useState(10);
  const [currency, setCurrency] = useState('BHD (Bahraini Dinar - 3 Decimals)');
  const [mfaCurrentCode, setMfaCurrentCode] = useState('');
  const [mfaVerifyCode, setMfaVerifyCode] = useState('');
  const [mfaSetupData, setMfaSetupData] = useState<{ secret: string; qrCodeUrl: string } | null>(null);
  const [isMfaWorking, setIsMfaWorking] = useState(false);

  const handleSaveApi = () => {
    setBackendUrl(inputUrl);
    setAdminApiKey(inputApiKey);
    showToast('Backend connection & session key updated', 'success');
    refreshHealthCheck();
  };

  const handleSavePlatform = (e: React.FormEvent) => {
    e.preventDefault();
    showToast('Platform legal entity settings updated', 'success');
  };

  const handleSetupMfa = async () => {
    setIsMfaWorking(true);
    const res = await ApiService.setupAdminMfa(mfaCurrentCode.trim() || undefined);
    setIsMfaWorking(false);
    if (!res.success || !res.secret || !res.qrCodeUrl) {
      showToast('MFA Setup Failed', 'error', res.error);
      return;
    }
    setMfaSetupData({ secret: res.secret, qrCodeUrl: res.qrCodeUrl });
    showToast('Scan QR or copy secret into Authenticator app', 'info');
  };

  const handleVerifyMfa = async (e: React.FormEvent) => {
    e.preventDefault();
    if (mfaVerifyCode.trim().length !== 6) {
      showToast('Enter a valid 6-digit code', 'warning');
      return;
    }
    setIsMfaWorking(true);
    const res = await ApiService.verifyAdminMfa(mfaVerifyCode.trim());
    setIsMfaWorking(false);
    if (!res.success) {
      showToast('MFA Verification Failed', 'error', res.error);
      return;
    }
    setAdminMfaEnabled(true);
    setMfaSetupData(null);
    setMfaCurrentCode('');
    setMfaVerifyCode('');
    showToast('Super-Admin TOTP MFA enabled', 'success');
  };

  const handleReset = () => {
    if (
      window.confirm(
        'Are you sure you want to reset all tenants, plans, invoices, and metrics to factory defaults?'
      )
    ) {
      resetToDefaults();
    }
  };

  return (
    <div className="space-y-6 max-w-4xl text-xs">
      {/* Platform Legal & Billing Identity */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm">
        <div className="flex items-center space-x-2.5 pb-4 border-b border-slate-800 mb-5">
          <Building2 className="w-5 h-5 text-indigo-400" />
          <div>
            <h3 className="text-base font-bold text-white tracking-tight">
              Software Owner Legal Identity & Tax Profile
            </h3>
            <p className="text-xs text-slate-400 mt-0.5">
              Appears on all customer SaaS subscription invoices and NBR compliance reports
            </p>
          </div>
        </div>

        <form onSubmit={handleSavePlatform} className="space-y-4">
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Legal Entity Company Name
              </label>
              <input
                type="text"
                value={platformName}
                onChange={(e) => setPlatformName(e.target.value)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none focus:border-indigo-500"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Bahrain Commercial Registration (CR)
              </label>
              <input
                type="text"
                value={crNumber}
                onChange={(e) => setCrNumber(e.target.value)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono focus:outline-none focus:border-indigo-500"
              />
            </div>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                NBR VAT Account Number
              </label>
              <input
                type="text"
                value={vatNumber}
                onChange={(e) => setVatNumber(e.target.value)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono focus:outline-none focus:border-indigo-500"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Default Bahrain VAT Rate (%)
              </label>
              <input
                type="number"
                value={vatRate}
                onChange={(e) => setVatRate(parseFloat(e.target.value) || 10)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono focus:outline-none focus:border-indigo-500"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Platform Ledger Currency
              </label>
              <input
                type="text"
                disabled
                value={currency}
                className="w-full bg-slate-800/40 border border-slate-700/60 rounded-xl px-3 py-2 text-slate-400 focus:outline-none"
              />
            </div>
          </div>

          <div className="flex justify-end pt-2">
            <button
              type="submit"
              className="px-4 py-2 rounded-xl text-xs font-semibold bg-indigo-600 hover:bg-indigo-500 text-white shadow-md shadow-indigo-600/20 flex items-center space-x-1.5 transition-all"
            >
              <Save className="w-3.5 h-3.5" />
              <span>Save Legal Details</span>
            </button>
          </div>
        </form>
      </div>

      {/* Backend Integration & API Bridge */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm">
        <div className="flex items-center space-x-2.5 pb-4 border-b border-slate-800 mb-5">
          <Server className="w-5 h-5 text-cyan-400" />
          <div>
            <h3 className="text-base font-bold text-white tracking-tight">
              Backend Fastify API Connectivity
            </h3>
            <p className="text-xs text-slate-400 mt-0.5">
              Connect to your live local Fastify server (`backend/src/server.ts`) or run standalone
            </p>
          </div>
        </div>

        <div className="space-y-4">
          <div className="flex items-center space-x-3 p-3.5 rounded-xl bg-slate-800/40 border border-slate-700/60">
            <span
              className={`w-3 h-3 rounded-full shrink-0 ${
                backendStatus.online ? 'bg-emerald-400 animate-pulse' : 'bg-rose-400'
              }`}
            />
            <div className="flex-1">
              <span className="font-bold text-white text-xs block">
                {backendStatus.online ? 'Fastify Backend API Reachable' : 'Backend Unreachable'}
              </span>
              <span className="text-slate-400 text-[11px]">
                {backendStatus.message || 'No response on port 3000'}
                {backendStatus.latencyMs !== undefined && ` (${backendStatus.latencyMs}ms)`}
              </span>
            </div>

            <button
              onClick={() => refreshHealthCheck()}
              className="px-3 py-1.5 rounded-lg text-xs font-semibold bg-slate-700 hover:bg-slate-600 text-white transition-all"
            >
              Re-test Ping
            </button>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-4 gap-3">
            <div className="md:col-span-2">
              <label className="block font-semibold text-slate-300 mb-1">
                Fastify Backend Endpoint Base URL (http/https only)
              </label>
              <input
                type="text"
                value={inputUrl}
                onChange={(e) => setInputUrl(e.target.value)}
                placeholder="http://localhost:3000"
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono focus:outline-none focus:border-indigo-500"
              />
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">
                Admin API Key (Session Only)
              </label>
              <input
                type="password"
                value={inputApiKey}
                onChange={(e) => setInputApiKey(e.target.value)}
                placeholder="Bearer ADMIN_API_KEY"
                autoComplete="off"
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono focus:outline-none focus:border-indigo-500"
              />
            </div>
            <div className="flex items-end">
              <button
                type="button"
                onClick={handleSaveApi}
                className="w-full py-2 rounded-xl text-xs font-semibold bg-indigo-600 hover:bg-indigo-500 text-white shadow-md shadow-indigo-600/20 transition-all"
              >
                Save Connection
              </button>
            </div>
          </div>

          <div>
            <label className="block font-semibold text-slate-300 mb-1.5">
              Active Data Source Mode
            </label>
            <div className="grid grid-cols-2 gap-3">
              <div
                onClick={() => setApiMode('MOCK')}
                className={`p-3.5 rounded-xl border cursor-pointer transition-all ${
                  apiMode === 'MOCK'
                    ? 'bg-indigo-600/15 border-indigo-500 shadow ring-1 ring-indigo-500/30'
                    : 'bg-slate-800/40 border-slate-700/60'
                }`}
              >
                <div className="font-bold text-white text-xs mb-1">Standalone Local Storage</div>
                <p className="text-slate-400 text-[11px]">
                  All mutations persist safely in your browser LocalStorage with zero server dependencies.
                </p>
              </div>

              <div
                onClick={() => setApiMode('LIVE_BACKEND')}
                className={`p-3.5 rounded-xl border cursor-pointer transition-all ${
                  apiMode === 'LIVE_BACKEND'
                    ? 'bg-indigo-600/15 border-indigo-500 shadow ring-1 ring-indigo-500/30'
                    : 'bg-slate-800/40 border-slate-700/60'
                }`}
              >
                <div className="font-bold text-white text-xs mb-1">Live Fastify Backend</div>
                <p className="text-slate-400 text-[11px]">
                  Queries and mutations route through `http://localhost:3000/api/v1/admin`.
                </p>
              </div>
            </div>
          </div>
        </div>
      </div>

      {/* Super-Admin Authenticator MFA */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm space-y-4">
        <div className="flex items-center justify-between pb-4 border-b border-slate-800">
          <div className="flex items-center space-x-2.5">
            <ShieldCheck className="w-5 h-5 text-emerald-400" />
            <div>
              <h3 className="text-base font-bold text-white tracking-tight">
                Super-Admin TOTP Two-Factor Authentication
              </h3>
              <p className="text-xs text-slate-400 mt-0.5">
                Protect Control Room logins and release publishing with an Authenticator app
              </p>
            </div>
          </div>

          <span
            className={`px-2.5 py-1 rounded-full text-[11px] font-semibold border ${
              adminUser?.isMfaEnabled
                ? 'bg-emerald-500/10 text-emerald-400 border-emerald-500/30'
                : 'bg-amber-500/10 text-amber-300 border-amber-500/30'
            }`}
          >
            {adminUser?.isMfaEnabled ? 'MFA Active' : 'MFA Not Enabled'}
          </span>
        </div>

        {apiMode !== 'LIVE_BACKEND' || !adminUser ? (
          <p className="text-slate-400">
            Sign in with a Platform Admin account in <strong>Live Fastify Backend</strong> mode to configure TOTP MFA.
          </p>
        ) : (
          <div className="space-y-4">
            <div className="flex flex-wrap items-end gap-3">
              {adminUser.isMfaEnabled && (
                <div>
                  <label className="block font-semibold text-slate-300 mb-1">
                    Current 6-Digit Code (required to rotate secret)
                  </label>
                  <input
                    type="text"
                    inputMode="numeric"
                    maxLength={6}
                    value={mfaCurrentCode}
                    onChange={(e) => setMfaCurrentCode(e.target.value.replace(/\D/g, ''))}
                    placeholder="000000"
                    className="w-44 bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono"
                  />
                </div>
              )}

              <button
                type="button"
                disabled={isMfaWorking}
                onClick={handleSetupMfa}
                className="flex items-center space-x-1.5 px-4 py-2 rounded-xl font-semibold bg-indigo-600 hover:bg-indigo-500 disabled:opacity-60 text-white"
              >
                <KeyRound className="w-3.5 h-3.5" />
                <span>{adminUser.isMfaEnabled ? 'Rotate TOTP Secret' : 'Generate TOTP Secret'}</span>
              </button>
            </div>

            {mfaSetupData && (
              <div className="p-4 rounded-xl bg-slate-950/70 border border-slate-800 grid grid-cols-1 md:grid-cols-2 gap-4 items-center">
                <div className="space-y-2">
                  {mfaSetupData.qrCodeUrl.startsWith('data:image/') ? (
                    <img
                      src={mfaSetupData.qrCodeUrl}
                      alt="TOTP Authenticator QR Code"
                      className="w-40 h-40 rounded-xl bg-white p-2"
                    />
                  ) : (
                    <div className="p-3 rounded-xl bg-slate-900 border border-slate-700 font-mono text-[11px] break-all text-slate-300">
                      {mfaSetupData.qrCodeUrl}
                    </div>
                  )}
                  <div className="text-[11px] text-slate-400">
                    Manual Key:{' '}
                    <code className="text-indigo-300 bg-slate-900 px-2 py-0.5 rounded font-mono select-all">
                      {mfaSetupData.secret}
                    </code>
                  </div>
                </div>

                <form onSubmit={handleVerifyMfa} className="space-y-3">
                  <label className="block font-semibold text-slate-300">
                    Enter 6-Digit Code from Authenticator App to Activate
                  </label>
                  <input
                    type="text"
                    required
                    inputMode="numeric"
                    maxLength={6}
                    value={mfaVerifyCode}
                    onChange={(e) => setMfaVerifyCode(e.target.value.replace(/\D/g, ''))}
                    placeholder="123456"
                    className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono tracking-widest"
                  />
                  <button
                    type="submit"
                    disabled={isMfaWorking}
                    className="px-4 py-2 rounded-xl font-bold bg-emerald-600 hover:bg-emerald-500 text-white"
                  >
                    Verify &amp; Activate MFA
                  </button>
                </form>
              </div>
            )}
          </div>
        )}
      </div>

      {/* Danger Zone: Factory Reset & Purge */}
      <div className="bg-slate-900 border border-rose-500/30 rounded-2xl p-6 shadow-sm space-y-4">
        <div className="flex items-center justify-between pb-4 border-b border-slate-800">
          <div>
            <h3 className="text-base font-bold text-rose-400">
              Purge Demo Data (Clean Production Slate)
            </h3>
            <p className="text-xs text-slate-400 mt-0.5">
              Permanently deletes demo companies, mock sales, and sample products from the backend database
            </p>
          </div>

          <button
            type="button"
            onClick={async () => {
              if (window.confirm('Delete all demo data from backend database and start with a clean slate?')) {
                await purgeDemoData();
              }
            }}
            className="flex items-center space-x-1.5 px-4 py-2 rounded-xl text-xs font-semibold bg-rose-600 hover:bg-rose-500 text-white shadow-md shadow-rose-600/20 transition-all"
          >
            <Trash2 className="w-3.5 h-3.5" />
            <span>Purge Backend Demo Data</span>
          </button>
        </div>

        <div className="flex items-center justify-between">
          <div>
            <h4 className="text-xs font-bold text-slate-300">
              Restore Demo Mock Catalog
            </h4>
            <p className="text-[11px] text-slate-400 mt-0.5">
              Re-populates local state with the 8 sample Bahrain demonstration merchants
            </p>
          </div>

          <button
            type="button"
            onClick={handleReset}
            className="flex items-center space-x-1.5 px-3 py-1.5 rounded-xl text-xs font-semibold bg-slate-800 text-slate-400 hover:text-white border border-slate-700 transition-all"
          >
            <RefreshCcw className="w-3.5 h-3.5" />
            <span>Reset Demo Data</span>
          </button>
        </div>
      </div>
    </div>
  );
};
