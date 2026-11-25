import React, { useState } from 'react';
import { Rocket, Clock, CheckCircle2, Ban, RefreshCw } from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { ReleaseSeverity } from '../../types/release';

export const ReleasesView: React.FC = () => {
  const { releases, refreshReleases, publishRelease, setReleaseStatus, apiMode } = useAdmin();

  const [version, setVersion] = useState('1.0.1');
  const [minRequiredVersion, setMinRequiredVersion] = useState('1.0.1');
  const [severity, setSeverity] = useState<ReleaseSeverity>('CRITICAL');
  const [graceHours, setGraceHours] = useState(72);
  const [downloadUrl, setDownloadUrl] = useState(
    'https://github.com/your-org/apex/releases/download/v1.0.1/ApexSetup-1.0.1.exe'
  );
  const [sha256, setSha256] = useState('');
  const [signature, setSignature] = useState('');
  const [releaseNotes, setReleaseNotes] = useState('');
  const [submitting, setSubmitting] = useState(false);

  const handlePublish = async (e: React.FormEvent) => {
    e.preventDefault();
    setSubmitting(true);
    await publishRelease({
      platform: 'windows',
      version: version.trim(),
      minRequiredVersion: minRequiredVersion.trim() || version.trim(),
      severity,
      graceHours,
      downloadUrl: downloadUrl.trim(),
      sha256: sha256.trim(),
      ...(signature.trim() ? { signature: signature.trim() } : {}),
      ...(releaseNotes.trim() ? { releaseNotes: releaseNotes.trim() } : {}),
    });
    setSubmitting(false);
  };

  return (
    <div className="space-y-6 text-xs">
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm">
        <div className="flex items-center justify-between pb-4 border-b border-slate-800 mb-5">
          <div className="flex items-center space-x-2.5">
            <Rocket className="w-5 h-5 text-indigo-400" />
            <div>
              <h3 className="text-base font-bold text-white tracking-tight">
                Publish V1 Desktop Patch &amp; 3-Day Critical Lock
              </h3>
              <p className="text-slate-400 text-xs mt-0.5">
                CRITICAL releases warn customer terminals immediately and lock new shifts/logins after grace hours.
              </p>
            </div>
          </div>

          <button
            type="button"
            onClick={() => refreshReleases()}
            className="px-3 py-1.5 rounded-lg bg-slate-800 hover:bg-slate-700 text-slate-200 border border-slate-700 flex items-center space-x-1.5"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Refresh</span>
          </button>
        </div>

        {apiMode !== 'LIVE_BACKEND' ? (
          <div className="p-4 rounded-xl bg-amber-500/10 border border-amber-500/30 text-amber-300">
            Switch to <strong>Fastify API</strong> mode to inspect and publish signed Windows releases.
          </div>
        ) : (
          <form onSubmit={handlePublish} className="space-y-4">
            <div className="grid grid-cols-1 md:grid-cols-4 gap-3">
              <div>
                <label className="block font-semibold text-slate-300 mb-1">Version (SemVer)</label>
                <input
                  type="text"
                  required
                  value={version}
                  onChange={(e) => setVersion(e.target.value)}
                  placeholder="1.0.1"
                  className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono"
                />
              </div>
              <div>
                <label className="block font-semibold text-slate-300 mb-1">Min Required Version</label>
                <input
                  type="text"
                  value={minRequiredVersion}
                  onChange={(e) => setMinRequiredVersion(e.target.value)}
                  placeholder="1.0.1"
                  className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono"
                />
              </div>
              <div>
                <label className="block font-semibold text-slate-300 mb-1">Severity Level</label>
                <select
                  value={severity}
                  onChange={(e) => setSeverity(e.target.value as ReleaseSeverity)}
                  className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white"
                >
                  <option value="OPTIONAL">OPTIONAL (Silent Notice)</option>
                  <option value="RECOMMENDED">RECOMMENDED (Prompt Banner)</option>
                  <option value="CRITICAL">CRITICAL (3-Day Auto-Lock)</option>
                </select>
              </div>
              <div>
                <label className="block font-semibold text-slate-300 mb-1">Grace Period (Hours)</label>
                <input
                  type="number"
                  min={0}
                  max={720}
                  value={graceHours}
                  onChange={(e) => setGraceHours(parseInt(e.target.value, 10) || 72)}
                  className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono"
                />
              </div>
            </div>

            <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
              <div>
                <label className="block font-semibold text-slate-300 mb-1">Signed Installer Download URL</label>
                <input
                  type="url"
                  required
                  value={downloadUrl}
                  onChange={(e) => setDownloadUrl(e.target.value)}
                  className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono"
                />
              </div>
              <div>
                <label className="block font-semibold text-slate-300 mb-1">Installer SHA-256 (64 hex chars)</label>
                <input
                  type="text"
                  required
                  value={sha256}
                  onChange={(e) => setSha256(e.target.value)}
                  placeholder="e3b0c44298fc1c149afbf4c8996fb924..."
                  className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono"
                />
              </div>
            </div>

            <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
              <div>
                <label className="block font-semibold text-slate-300 mb-1">
                  Ed25519 Signature (leave blank if server holds APEX_RELEASE_PRIVATE_KEY)
                </label>
                <input
                  type="text"
                  value={signature}
                  onChange={(e) => setSignature(e.target.value)}
                  placeholder="Base64 Ed25519 signature"
                  className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white font-mono"
                />
              </div>
              <div>
                <label className="block font-semibold text-slate-300 mb-1">Release Notes</label>
                <input
                  type="text"
                  value={releaseNotes}
                  onChange={(e) => setReleaseNotes(e.target.value)}
                  placeholder="Security & NBR tax patch summary"
                  className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white"
                />
              </div>
            </div>

            <div className="flex justify-end">
              <button
                type="submit"
                disabled={submitting}
                className="px-4 py-2 rounded-xl font-bold bg-indigo-600 hover:bg-indigo-500 disabled:opacity-60 text-white shadow-md"
              >
                {submitting ? 'Publishing Manifest...' : 'Publish Signed Release'}
              </button>
            </div>
          </form>
        )}
      </div>

      {/* Release History */}
      <div className="bg-slate-900 border border-slate-800 rounded-2xl p-6 shadow-sm">
        <h4 className="text-sm font-bold text-white mb-4">Published Releases ({releases.length})</h4>
        {releases.length === 0 ? (
          <p className="text-slate-400">No desktop releases registered yet. Tag a release in GitHub or publish above.</p>
        ) : (
          <div className="space-y-3">
            {releases.map((r) => (
              <div
                key={r.id}
                className="p-4 rounded-xl bg-slate-800/50 border border-slate-700/70 flex flex-wrap items-center justify-between gap-4"
              >
                <div className="space-y-1">
                  <div className="flex items-center space-x-2">
                    <span className="font-mono font-bold text-sm text-white">
                      {r.platform.toUpperCase()} v{r.version}
                    </span>
                    <span
                      className={`px-2 py-0.5 rounded-full text-[10px] font-bold ${
                        r.severity === 'CRITICAL'
                          ? 'bg-rose-500/20 text-rose-300 border border-rose-500/30'
                          : r.severity === 'RECOMMENDED'
                          ? 'bg-amber-500/20 text-amber-300 border border-amber-500/30'
                          : 'bg-sky-500/20 text-sky-300 border border-sky-500/30'
                      }`}
                    >
                      {r.severity}
                    </span>
                    {!r.isActive && (
                      <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-slate-700 text-slate-300">
                        DEACTIVATED
                      </span>
                    )}
                  </div>
                  <div className="text-slate-400 flex items-center space-x-3">
                    <span>Min required: v{r.minRequiredVersion}</span>
                    {r.lockAfterUtc && (
                      <span className="flex items-center space-x-1 text-rose-300">
                        <Clock className="w-3 h-3" />
                        <span>Locks after: {new Date(r.lockAfterUtc).toLocaleString()}</span>
                      </span>
                    )}
                  </div>
                  {r.releaseNotes && <p className="text-slate-300">{r.releaseNotes}</p>}
                </div>

                <button
                  type="button"
                  onClick={() => setReleaseStatus(r.id, !r.isActive)}
                  className={`px-3 py-1.5 rounded-lg font-semibold flex items-center space-x-1.5 border ${
                    r.isActive
                      ? 'bg-rose-500/10 text-rose-300 border-rose-500/30 hover:bg-rose-500/20'
                      : 'bg-emerald-500/10 text-emerald-300 border-emerald-500/30 hover:bg-emerald-500/20'
                  }`}
                >
                  {r.isActive ? <Ban className="w-3.5 h-3.5" /> : <CheckCircle2 className="w-3.5 h-3.5" />}
                  <span>{r.isActive ? 'Rollback / Deactivate' : 'Re-Activate'}</span>
                </button>
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
};
