import { useEffect, useState } from 'react';
import {
  AlertTriangle,
  CheckCircle2,
  Copy,
  CreditCard,
  RefreshCw,
  Server,
  ShieldCheck,
  Webhook,
  XCircle,
} from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import { storefrontApi } from '../../api/storefront';
import { PaymentStatus } from '../../types/storefront';

/**
 * Read-only payment gateway status. Razorpay keys are deployment configuration: they are set
 * as environment variables on the store's server by whoever runs the deployment, never typed
 * into or shown by the admin panel, so a stolen admin login cannot redirect customer payments.
 */
export default function AdminPaymentSettings({ embedded = false }: { embedded?: boolean }) {
  const [status, setStatus] = useState<PaymentStatus | null>(null);
  const [loading, setLoading] = useState(true);

  const load = async () => {
    setLoading(true);
    try {
      setStatus(await storefrontApi.getPaymentStatus());
    } catch (err) {
      const message = (err as { response?: { data?: { error?: string } } }).response?.data?.error || 'Failed to load payment status';
      toast.error(message, { toastId: `payment-status-${message}` });
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    load();
  }, []);

  const webhookUrl = status ? `${window.location.origin}${status.webhook_path}` : '';

  const copyWebhookUrl = async () => {
    try {
      await navigator.clipboard.writeText(webhookUrl);
      toast.success('Webhook URL copied', { toastId: 'webhook-url-copied' });
    } catch {
      toast.error('Could not copy; select the URL and copy it manually.', { toastId: 'webhook-url-copy-failed' });
    }
  };

  const lastWebhookAt = status?.last_webhook?.received_at
    ? new Date(status.last_webhook.received_at).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short' })
    : null;

  return (
    <div className={embedded ? 'space-y-8' : 'max-w-4xl mx-auto space-y-8'}>
      {/* ── Page Header (omitted inside Settings, which has its own) ── */}
      <div className={`${embedded ? 'hidden' : ''} bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 flex items-start justify-between gap-4`}>
        <div className="flex items-center gap-3">
          <div className="w-10 h-10 bg-indigo-50 border border-indigo-100 rounded-xl flex items-center justify-center text-indigo-600">
            <CreditCard className="w-5 h-5" />
          </div>
          <div>
            <h1 className="text-2xl sm:text-3xl font-extrabold text-neutral-900 tracking-tight">Payments</h1>
            <p className="text-xs sm:text-sm text-neutral-500 mt-0.5">
              Razorpay connection for this store. Keys are set on the server, not in the admin panel.
            </p>
          </div>
        </div>
        <button
          type="button"
          onClick={load}
          disabled={loading}
          className="inline-flex items-center gap-1.5 rounded-lg border border-neutral-200 px-3 py-1.5 text-xs font-medium text-neutral-700 hover:bg-neutral-50 disabled:opacity-50"
        >
          <RefreshCw className={`w-3.5 h-3.5 ${loading ? 'animate-spin' : ''}`} />
          Refresh
        </button>
      </div>

      {loading && !status ? (
        <div className="bg-white rounded-2xl p-8 shadow-sm border border-neutral-200/80 text-sm text-neutral-500">
          Loading payment status…
        </div>
      ) : status ? (
        <>
          {/* ── Warnings ── */}
          {status.warnings.length > 0 && (
            <div className="space-y-3" data-testid="payment-warnings">
              {status.warnings.map((w) => (
                <div
                  key={w.code}
                  role="alert"
                  className="bg-amber-50 border border-amber-200/80 rounded-2xl p-4 text-amber-900 flex items-start gap-3 text-sm"
                >
                  <AlertTriangle className="w-5 h-5 text-amber-600 shrink-0 mt-0.5" />
                  <span>{w.message}</span>
                </div>
              ))}
            </div>
          )}

          {/* ── Connection ── */}
          <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-6">
            <div className="flex items-center justify-between border-b pb-4">
              <div className="flex items-center gap-3">
                <ShieldCheck className={`w-6 h-6 ${status.configured ? 'text-emerald-600' : 'text-neutral-400'}`} />
                <h2 className="text-lg font-bold text-neutral-900">Razorpay connection</h2>
              </div>
              <span
                className={`inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold ${
                  status.configured
                    ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
                    : 'bg-red-50 text-red-700 border border-red-200'
                }`}
              >
                <span className={`w-2 h-2 rounded-full ${status.configured ? 'bg-emerald-500' : 'bg-red-500'}`} />
                {status.configured ? 'Connected' : 'Not connected'}
              </span>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
              <div className="p-4 bg-neutral-50 rounded-xl border border-neutral-200">
                <span className="block text-xs font-medium text-neutral-500">Mode</span>
                {status.mode ? (
                  <span className={`text-sm font-bold ${status.mode === 'live' ? 'text-emerald-700' : 'text-amber-700'}`}>
                    {status.mode === 'live' ? 'Live (real payments)' : 'Test (no real money)'}
                  </span>
                ) : (
                  <span className="text-sm font-bold text-neutral-400">—</span>
                )}
              </div>
              <div className="p-4 bg-neutral-50 rounded-xl border border-neutral-200">
                <span className="block text-xs font-medium text-neutral-500">Key ID</span>
                <code className="text-sm font-mono font-bold text-neutral-800">
                  {status.key_id_hint ? `••••${status.key_id_hint}` : '—'}
                </code>
              </div>
              <div className="p-4 bg-neutral-50 rounded-xl border border-neutral-200">
                <span className="block text-xs font-medium text-neutral-500">Webhook secret</span>
                <span className={`inline-flex items-center gap-1 text-sm font-bold ${status.webhook_secret_configured ? 'text-emerald-700' : 'text-red-700'}`}>
                  {status.webhook_secret_configured ? <CheckCircle2 className="w-4 h-4" /> : <XCircle className="w-4 h-4" />}
                  {status.webhook_secret_configured ? 'Set' : 'Missing'}
                </span>
              </div>
            </div>
          </div>

          {/* ── Webhook ── */}
          <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-5">
            <h2 className="text-lg font-bold text-neutral-900 flex items-center gap-2 border-b pb-4">
              <Webhook className="w-5 h-5 text-indigo-600" />
              Webhook
            </h2>
            <div>
              <span className="block text-xs font-medium text-neutral-500 mb-1">Webhook URL (add this in the Razorpay dashboard)</span>
              <div className="flex items-center gap-2">
                <code className="flex-1 min-w-0 truncate rounded-lg bg-neutral-50 border border-neutral-200 px-3 py-2 text-xs font-mono text-neutral-800">
                  {webhookUrl}
                </code>
                <button
                  type="button"
                  onClick={copyWebhookUrl}
                  aria-label="Copy webhook URL"
                  className="shrink-0 rounded-lg border border-neutral-200 p-2 text-neutral-600 hover:bg-neutral-50"
                >
                  <Copy className="w-4 h-4" />
                </button>
              </div>
            </div>
            <div>
              <span className="block text-xs font-medium text-neutral-500 mb-1.5">Events to enable</span>
              <div className="flex flex-wrap gap-1.5">
                {status.webhook_events.map((e) => (
                  <code key={e} className="rounded-md bg-neutral-100 px-2 py-0.5 text-[11px] font-mono text-neutral-700">{e}</code>
                ))}
              </div>
            </div>
            <div className="text-sm">
              <span className="block text-xs font-medium text-neutral-500 mb-1">Last webhook processed</span>
              {status.last_webhook && lastWebhookAt ? (
                <span className="text-neutral-800">
                  {lastWebhookAt} · <code className="text-xs">{status.last_webhook.event_type}</code> ·{' '}
                  <span className="text-neutral-500">{status.last_webhook.status.replace(/_/g, ' ')}</span>
                </span>
              ) : (
                <span className="text-neutral-500">None yet. A successful test payment should show one here within a minute.</span>
              )}
            </div>
          </div>

          {/* ── How keys are managed ── */}
          <div className="bg-neutral-50 rounded-2xl p-6 border border-neutral-200/80 text-sm text-neutral-700 space-y-2">
            <h3 className="font-semibold text-neutral-900 flex items-center gap-2">
              <Server className="w-4 h-4 text-neutral-500" />
              Changing keys
            </h3>
            <p>
              Razorpay keys are set as environment variables on this store's server
              ({status.env_vars.map((v, i) => (
                <span key={v}>
                  {i > 0 && ', '}
                  <code className="text-xs">{v}</code>
                </span>
              ))}) and take effect after a restart. To switch from test to live mode or rotate a key, ask whoever
              manages your store's hosting.
            </p>
            <p className="text-xs text-neutral-500">
              Keys can't be entered here on purpose: if an admin login were ever stolen, it couldn't be used to send
              your customers' payments to someone else's Razorpay account.
            </p>
          </div>
        </>
      ) : null}
    </div>
  );
}
