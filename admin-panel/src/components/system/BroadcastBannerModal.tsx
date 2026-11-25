import React, { useState } from 'react';
import { X, Megaphone, ArrowRight } from 'lucide-react';
import { useAdmin } from '../../context/adminContextShared';
import { BroadcastAnnouncement } from '../../types/system';

interface BroadcastBannerModalProps {
  onClose: () => void;
}

export const BroadcastBannerModal: React.FC<BroadcastBannerModalProps> = ({ onClose }) => {
  const { addAnnouncement } = useAdmin();

  const [title, setTitle] = useState('');
  const [message, setMessage] = useState('');
  const [level, setLevel] = useState<BroadcastAnnouncement['level']>('INFO');
  const [targetAudience, setTargetAudience] = useState<BroadcastAnnouncement['targetAudience']>('ALL');
  const [durationDays, setDurationDays] = useState(3);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!title || !message) return;

    const from = new Date().toISOString();
    const until = new Date(Date.now() + durationDays * 24 * 60 * 60 * 1000).toISOString();

    addAnnouncement({
      title,
      message,
      level,
      targetAudience,
      activeFrom: from,
      activeUntil: until,
      dismissible: true,
      isActive: true,
    });

    onClose();
  };

  return (
    <div className="fixed inset-0 z-50 bg-black/70 backdrop-blur-sm flex items-center justify-center p-4">
      <div className="bg-slate-900 border border-slate-800 rounded-2xl max-w-lg w-full p-6 shadow-2xl animate-in fade-in zoom-in-95">
        <div className="flex items-center justify-between pb-3 border-b border-slate-800">
          <div className="flex items-center space-x-2">
            <Megaphone className="w-5 h-5 text-amber-400" />
            <div>
              <h3 className="text-base font-bold text-white">Broadcast Platform Announcement</h3>
              <p className="text-xs text-slate-400">Pushes banner to all customer POS & web dashboards</p>
            </div>
          </div>
          <button
            onClick={onClose}
            className="p-1 rounded-lg text-slate-400 hover:text-white hover:bg-slate-800"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="mt-4 space-y-4 text-xs">
          <div>
            <label className="block font-semibold text-slate-300 mb-1">Alert Headline *</label>
            <input
              type="text"
              required
              value={title}
              onChange={(e) => setTitle(e.target.value)}
              placeholder="e.g. Scheduled NBR VAT 2.0 Compliance Patch"
              className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none focus:border-indigo-500 font-medium"
            />
          </div>

          <div>
            <label className="block font-semibold text-slate-300 mb-1">Announcement Message *</label>
            <textarea
              rows={3}
              required
              value={message}
              onChange={(e) => setMessage(e.target.value)}
              placeholder="Explain the scheduled event, maintenance window, or new feature launch..."
              className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none focus:border-indigo-500"
            />
          </div>

          <div className="grid grid-cols-2 gap-3">
            <div>
              <label className="block font-semibold text-slate-300 mb-1">Severity Level</label>
              <select
                value={level}
                onChange={(e) => setLevel(e.target.value as any)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none"
              >
                <option value="INFO">Informational (Blue)</option>
                <option value="WARNING">Important Notice (Yellow)</option>
                <option value="CRITICAL">Critical Maintenance (Red)</option>
              </select>
            </div>
            <div>
              <label className="block font-semibold text-slate-300 mb-1">Target Audience</label>
              <select
                value={targetAudience}
                onChange={(e) => setTargetAudience(e.target.value as any)}
                className="w-full bg-slate-800 border border-slate-700 rounded-xl px-3 py-2 text-white focus:outline-none"
              >
                <option value="ALL">All Tenants</option>
                <option value="ACTIVE">Paid Customers Only</option>
                <option value="TRIAL">Trial Evaluation Accounts</option>
              </select>
            </div>
          </div>

          <div>
            <label className="block font-semibold text-slate-300 mb-1">
              Display Duration: {durationDays} Days
            </label>
            <input
              type="range"
              min="1"
              max="14"
              value={durationDays}
              onChange={(e) => setDurationDays(parseInt(e.target.value))}
              className="w-full accent-indigo-500"
            />
          </div>

          <div className="pt-3 border-t border-slate-800 flex justify-end space-x-2">
            <button
              type="button"
              onClick={onClose}
              className="px-4 py-2 rounded-xl text-xs font-semibold text-slate-400 hover:text-white hover:bg-slate-800"
            >
              Cancel
            </button>
            <button
              type="submit"
              className="px-5 py-2 rounded-xl text-xs font-semibold bg-amber-500 hover:bg-amber-400 text-slate-950 font-bold shadow-lg shadow-amber-500/20 flex items-center space-x-1.5"
            >
              <span>Publish Global Banner</span>
              <ArrowRight className="w-3.5 h-3.5" />
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};
