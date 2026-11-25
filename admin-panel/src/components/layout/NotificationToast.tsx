import React from 'react';
import { CheckCircle2, AlertCircle, Info, AlertTriangle, X } from 'lucide-react';
import { useAdmin, ToastMessage } from '../../context/adminContextShared';

export const NotificationToast: React.FC = () => {
  const { toasts, dismissToast } = useAdmin();

  if (toasts.length === 0) return null;

  const getIcon = (type: ToastMessage['type']) => {
    switch (type) {
      case 'success':
        return <CheckCircle2 className="w-4 h-4 text-emerald-400 shrink-0" />;
      case 'error':
        return <AlertCircle className="w-4 h-4 text-rose-400 shrink-0" />;
      case 'warning':
        return <AlertTriangle className="w-4 h-4 text-amber-400 shrink-0" />;
      default:
        return <Info className="w-4 h-4 text-sky-400 shrink-0" />;
    }
  };

  const getBorderColor = (type: ToastMessage['type']) => {
    switch (type) {
      case 'success':
        return 'border-emerald-500/30 bg-slate-900/95';
      case 'error':
        return 'border-rose-500/30 bg-slate-900/95';
      case 'warning':
        return 'border-amber-500/30 bg-slate-900/95';
      default:
        return 'border-sky-500/30 bg-slate-900/95';
    }
  };

  return (
    <div className="fixed bottom-5 right-5 z-50 flex flex-col space-y-2 max-w-sm w-full pointer-events-none">
      {toasts.map((t) => (
        <div
          key={t.id}
          className={`pointer-events-auto flex items-start justify-between p-3.5 rounded-xl border shadow-xl backdrop-blur-md transition-all animate-in fade-in slide-in-from-bottom-2 ${getBorderColor(
            t.type
          )}`}
        >
          <div className="flex items-start space-x-3">
            <div className="mt-0.5">{getIcon(t.type)}</div>
            <div>
              <div className="text-xs font-semibold text-white">{t.title}</div>
              {t.message && <div className="text-xs text-slate-400 mt-0.5">{t.message}</div>}
            </div>
          </div>
          <button
            onClick={() => dismissToast(t.id)}
            className="text-slate-500 hover:text-slate-300 p-1 rounded-md transition-colors"
          >
            <X className="w-3.5 h-3.5" />
          </button>
        </div>
      ))}
    </div>
  );
};
