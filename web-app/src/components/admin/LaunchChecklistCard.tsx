import { useCallback, useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { AlertTriangle, CheckCircle2, ClipboardCheck, RefreshCw, XCircle } from 'lucide-react';
import { storefrontApi } from '../../api/storefront';
import { LaunchChecklist, LaunchChecklistItem } from '../../types/storefront';

const STATUS_STYLE: Record<LaunchChecklistItem['status'], { icon: typeof CheckCircle2; className: string }> = {
  ok: { icon: CheckCircle2, className: 'text-emerald-600' },
  warn: { icon: AlertTriangle, className: 'text-amber-600' },
  fail: { icon: XCircle, className: 'text-red-600' },
};

/**
 * What the store still needs before taking real orders, from GET /admin/launch_checklist.
 * `compact` (dashboard) lists only what needs attention; the full view (Settings › Store status)
 * lists every check.
 */
export default function LaunchChecklistCard({ compact = false }: { compact?: boolean }) {
  const [checklist, setChecklist] = useState<LaunchChecklist | null>(null);
  const [loading, setLoading] = useState(true);
  const [failed, setFailed] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      setChecklist(await storefrontApi.getLaunchChecklist());
      setFailed(false);
    } catch {
      setFailed(true);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  if (failed && !checklist) {
    return (
      <div className="bg-white rounded-2xl p-5 border border-neutral-200/80 text-sm text-neutral-500">
        Couldn't load the launch checklist. <button type="button" onClick={load} className="text-primary-600 font-semibold hover:underline">Retry</button>
      </div>
    );
  }
  if (!checklist) {
    return <div className="bg-white rounded-2xl p-5 border border-neutral-200/80 text-sm text-neutral-500">Checking your store…</div>;
  }

  const failing = checklist.items.filter((i) => i.status === 'fail');
  const warnings = checklist.items.filter((i) => i.status === 'warn');
  const shown = compact ? [...failing, ...warnings] : checklist.items;

  const summary = !checklist.ready
    ? `${failing.length} ${failing.length === 1 ? 'item' : 'items'} to fix before you can take real orders`
    : warnings.length
      ? `Ready to launch · ${warnings.length} ${warnings.length === 1 ? 'thing' : 'things'} worth a look`
      : 'Ready to launch: everything checks out';

  return (
    <div
      data-testid="launch-checklist"
      className={`bg-white rounded-2xl p-5 sm:p-6 shadow-sm border ${checklist.ready ? 'border-neutral-200/80' : 'border-red-200'}`}
    >
      <div className="flex items-start justify-between gap-4">
        <div className="flex items-center gap-3">
          <div className={`w-10 h-10 rounded-xl flex items-center justify-center ${checklist.ready ? 'bg-emerald-50 text-emerald-600' : 'bg-red-50 text-red-600'}`}>
            <ClipboardCheck className="w-5 h-5" />
          </div>
          <div>
            <h2 className="text-lg font-bold text-neutral-900">Launch checklist</h2>
            <p className={`text-xs font-medium ${checklist.ready ? 'text-emerald-700' : 'text-red-700'}`}>{summary}</p>
          </div>
        </div>
        <button
          type="button"
          onClick={load}
          disabled={loading}
          aria-label="Re-check"
          className="shrink-0 rounded-lg border border-neutral-200 p-2 text-neutral-500 hover:bg-neutral-50 disabled:opacity-50"
        >
          <RefreshCw className={`w-4 h-4 ${loading ? 'animate-spin' : ''}`} />
        </button>
      </div>

      {shown.length > 0 && (
        <ul className="mt-4 divide-y divide-neutral-100">
          {shown.map((item) => {
            const { icon: Icon, className } = STATUS_STYLE[item.status];
            return (
              <li key={item.key} className="flex items-start gap-3 py-3">
                <Icon className={`w-5 h-5 shrink-0 mt-0.5 ${className}`} />
                <div className="flex-1 min-w-0">
                  <p className="text-sm font-semibold text-neutral-900">{item.label}</p>
                  <p className="text-xs text-neutral-600 mt-0.5">{item.detail}</p>
                </div>
                {item.action && item.status !== 'ok' && (
                  <Link to={item.action} className="shrink-0 text-xs font-semibold text-primary-600 hover:underline mt-0.5">
                    Fix
                  </Link>
                )}
              </li>
            );
          })}
        </ul>
      )}
    </div>
  );
}
