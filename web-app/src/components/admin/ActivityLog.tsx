import { useEffect, useState } from 'react';
import { ChevronLeft, ChevronRight, History } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../ui/Button';
import { formatMoney, type Money } from '../../lib/money';
import { activityApi, ActivityCategory, ActivityEvent, ActivityPage } from '../../api/activity';
import { apiErrorMessage } from '../../utils/apiError';
import { ROLE_LABELS } from '../../utils/roles';
import { REJECTION_REASONS, type RejectionReason } from '../../lib/reviewRules';
import type { UserRole } from '../../types';

const FILTERS: { id: ActivityCategory | 'all'; label: string }[] = [
  { id: 'all', label: 'All' },
  { id: 'settings', label: 'Settings' },
  { id: 'store', label: 'Publishing' },
  { id: 'team', label: 'Team' },
  { id: 'money', label: 'Money' },
  { id: 'content', label: 'Store content' },
];

const PER_PAGE = 20;

const ACRONYMS: Record<string, string> = { gst: 'GST', gstin: 'GSTIN', cin: 'CIN', llpin: 'LLPIN', url: 'URL', upi: 'UPI' };

// "business_settings.gst_state" → "GST state"; "storefront_config.legal.legal_entity_name" → "Legal › Legal entity name"
const fieldLabel = (path: string): string => {
  const parts = path.split('.').filter((part) => part !== 'storefront_config' && part !== 'business_settings');
  return parts
    .map((part) => {
      const words = part.split('_').map((word) => ACRONYMS[word] ?? word);
      const text = words.join(' ');
      return text.charAt(0).toUpperCase() + text.slice(1);
    })
    .join(' › ');
};

const formatValue = (value: unknown): string => {
  if (value === null || value === undefined || value === '') return '(empty)';
  if (typeof value === 'boolean') return value ? 'Yes' : 'No';
  if (typeof value === 'object') return JSON.stringify(value);
  return String(value);
};

const MONEY_KEYS: Record<string, string> = {
  amount: 'Amount',
  refund_amount: 'Refund',
  calculated_refund_amount: "Returned items' value",
};

const details = (event: ActivityEvent): string[] => {
  const lines: string[] = [];
  Object.entries(MONEY_KEYS).forEach(([key, label]) => {
    const value = event.metadata[key];
    if (value !== undefined && value !== null) lines.push(`${label}: ${formatMoney(value as Money, { showPaise: true })}`);
  });
  if (typeof event.metadata.order_number === 'string' && event.subject?.type !== 'Order') lines.push(`Order ${event.metadata.order_number}`);
  if (typeof event.metadata.role === 'string') lines.push(`Role: ${ROLE_LABELS[event.metadata.role as UserRole] ?? event.metadata.role}`);
  if (event.metadata.existing_account === true) lines.push('Existing customer account (password reset)');
  const list = (key: string) => (Array.isArray(event.metadata[key]) ? (event.metadata[key] as unknown[]).map(String) : []);
  if (list('products_added').length) lines.push(`Added: ${list('products_added').join(', ')}`);
  if (list('products_removed').length) lines.push(`Removed: ${list('products_removed').join(', ')}`);
  if (list('order').length) lines.push(`New order: ${list('order').join(' → ')}`);
  if (event.metadata.image === 'replaced') lines.push('New image');
  if (typeof event.metadata.rating === 'number') lines.push(`${event.metadata.rating} ${event.metadata.rating === 1 ? 'star' : 'stars'}`);
  if (typeof event.metadata.rejection_reason === 'string') lines.push(`Reason: ${REJECTION_REASONS[event.metadata.rejection_reason as RejectionReason] ?? event.metadata.rejection_reason}`);
  ['reason', 'notes'].forEach((key) => {
    const value = event.metadata[key];
    if (typeof value === 'string' && value) lines.push(`${key === 'reason' ? 'Reason' : 'Note'}: ${value}`);
  });
  return lines;
};

const actorLabel = (event: ActivityEvent): string => {
  const who = event.actor.name || event.actor.email || 'System';
  const role = event.actor.role ? ROLE_LABELS[event.actor.role as UserRole] ?? event.actor.role : null;
  return role ? `${who} (${role.toLowerCase()})` : who;
};

/**
 * Settings › Activity (owners only): who changed settings, publishing, the team, and money moved
 * by hand or by a cancellation or return, with old and new values. The log can't be edited.
 */
export default function ActivityLog() {
  const [filter, setFilter] = useState<ActivityCategory | 'all'>('all');
  const [page, setPage] = useState(1);
  const [result, setResult] = useState<ActivityPage | null>(null);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    activityApi
      .list({ page, per_page: PER_PAGE, category: filter === 'all' ? undefined : filter })
      .then((data) => {
        if (!cancelled) setResult(data);
      })
      .catch((error) => {
        if (!cancelled) toast.error(apiErrorMessage(error, "Couldn't load the activity log"));
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [filter, page]);

  const events = result?.data ?? [];
  const totalPages = result?.meta.total_pages ?? 1;

  return (
    <div className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 overflow-hidden">
      <div className="p-6 sm:px-8 border-b border-neutral-100 space-y-4">
        <div>
          <h2 className="text-lg font-bold text-neutral-900 flex items-center gap-2">
            <History className="w-5 h-5 text-primary-600" />
            Activity
          </h2>
          <p className="text-sm text-neutral-500 mt-1">
            Changes to settings, publishing and the team, and money moved by hand or by cancellations and returns. Entries can't be edited or deleted.
          </p>
        </div>
        <div role="tablist" className="flex flex-wrap gap-2">
          {FILTERS.map((f) => (
            <button
              key={f.id}
              role="tab"
              aria-selected={filter === f.id}
              onClick={() => {
                setFilter(f.id);
                setPage(1);
              }}
              className={`px-3 py-1.5 rounded-full text-sm font-medium border transition-colors ${filter === f.id
                ? 'bg-primary-600 text-white border-primary-600'
                : 'bg-white text-neutral-600 border-neutral-200 hover:bg-neutral-50'
                }`}
            >
              {f.label}
            </button>
          ))}
        </div>
      </div>

      {loading && !result ? (
        <p className="p-6 sm:px-8 text-sm text-neutral-500">Loading…</p>
      ) : events.length === 0 ? (
        <p className="p-6 sm:px-8 text-sm text-neutral-500">Nothing here yet.</p>
      ) : (
        <ol className={`divide-y divide-neutral-100 ${loading ? 'opacity-60' : ''}`}>
          {events.map((event) => {
            const changes = Object.entries(event.changes);
            const extra = details(event);
            return (
              <li key={event.id} className="p-4 sm:px-8 space-y-2">
                <div className="flex flex-col sm:flex-row sm:items-baseline sm:justify-between gap-1">
                  <p className="text-sm text-neutral-900">
                    <span className="font-semibold">{actorLabel(event)}</span>{' '}
                    <span className="lowercase">{event.description}</span>
                    {event.subject?.label && <span className="text-neutral-600">: {event.subject.label}</span>}
                  </p>
                  <time dateTime={event.created_at} className="text-xs text-neutral-500 shrink-0">
                    {new Date(event.created_at).toLocaleString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })}
                  </time>
                </div>

                {changes.length > 0 && (
                  <dl className="text-xs grid grid-cols-1 sm:grid-cols-[minmax(0,14rem)_1fr] gap-x-4 gap-y-1 bg-neutral-50 rounded-lg p-3">
                    {changes.map(([path, change]) => (
                      <div key={path} className="contents">
                        <dt className="text-neutral-500">{fieldLabel(path)}</dt>
                        <dd className="text-neutral-800 break-words">
                          <span className="line-through text-neutral-400">{formatValue(change.from)}</span>
                          {' → '}
                          <span className="font-medium">{formatValue(change.to)}</span>
                        </dd>
                      </div>
                    ))}
                  </dl>
                )}

                {extra.length > 0 && <p className="text-xs text-neutral-600">{extra.join(' · ')}</p>}
                {event.ip_address && <p className="text-[11px] text-neutral-400">From {event.ip_address}</p>}
              </li>
            );
          })}
        </ol>
      )}

      {totalPages > 1 && (
        <div className="p-4 sm:px-8 border-t border-neutral-100 flex items-center justify-between">
          <Button size="sm" variant="outline" onClick={() => setPage((p) => p - 1)} disabled={page <= 1 || loading} leftIcon={<ChevronLeft className="w-4 h-4" />}>
            Newer
          </Button>
          <span className="text-xs text-neutral-500">Page {page} of {totalPages}</span>
          <Button size="sm" variant="outline" onClick={() => setPage((p) => p + 1)} disabled={page >= totalPages || loading}>
            Older <ChevronRight className="w-4 h-4 ml-1" />
          </Button>
        </div>
      )}
    </div>
  );
}
