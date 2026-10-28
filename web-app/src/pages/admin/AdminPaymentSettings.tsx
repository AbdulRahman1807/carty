import { useState, useEffect } from 'react';
import {
  CreditCard,
  ShieldCheck,
  Key,
  Lock,
  Webhook,
  AlertTriangle,
  Trash2,
  RotateCw,
  Eye,
  EyeOff,
  Info
} from 'lucide-react';
import Button from '../../components/ui/Button';
import Input from '../../components/ui/Input';
import { storefrontApi } from '../../api/storefront';
import { useAuth } from '../../contexts/AuthContext';
import { PaymentConfigData } from '../../types/storefront';
import { toast } from 'react-toastify';

export default function AdminPaymentSettings() {
  const { user } = useAuth();

  const [loading, setLoading] = useState(true);
  const [submitting, setSubmitting] = useState(false);
  const [revoking, setRevoking] = useState(false);
  const [config, setConfig] = useState<PaymentConfigData | null>(null);

  // Form states (Raw secrets are write-only, never prefilled)
  const [keyId, setKeyId] = useState('');
  const [keySecret, setKeySecret] = useState('');
  const [webhookSecret, setWebhookSecret] = useState('');
  const [environment, setEnvironment] = useState<'production' | 'test'>('test');

  const [showKeySecret, setShowKeySecret] = useState(false);
  const [showWebhookSecret, setShowWebhookSecret] = useState(false);
  const [showRevokeModal, setShowRevokeModal] = useState(false);

  const isEmailVerified = Boolean(user?.emailVerified);

  const fetchConfig = async () => {
    setLoading(true);
    try {
      const data = await storefrontApi.getPaymentConfig();
      setConfig(data);
    } catch (err: any) {
      const errorMsg = err.response?.data?.error || 'Failed to load payment credentials status';
      toast.error(errorMsg, { toastId: `payment-config-load-${errorMsg}` });
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    fetchConfig();
  }, []);

  const handleSave = async (e: React.FormEvent) => {
    e.preventDefault();

    if (!isEmailVerified) {
      toast.error('Email verification required before configuring payment credentials.', { toastId: 'payment-config-unverified' });
      return;
    }

    if (!keyId.trim() || !keySecret.trim() || !webhookSecret.trim()) {
      toast.error('Key ID, Key Secret, and Webhook Secret are all required.', { toastId: 'payment-config-missing-fields' });
      return;
    }

    setSubmitting(true);
    try {
      const updated = await storefrontApi.savePaymentConfig({
        key_id: keyId.trim(),
        key_secret: keySecret.trim(),
        webhook_secret: webhookSecret.trim(),
        environment,
      });

      setConfig(updated);
      // Clear write-only secret inputs from memory immediately after save
      setKeySecret('');
      setWebhookSecret('');
      toast.success('Razorpay credentials updated and encrypted successfully!');
    } catch (err: any) {
      const errorMsg = err.response?.data?.error || err.message || 'Failed to save payment credentials';
      toast.error(errorMsg, { toastId: `payment-config-save-${errorMsg}` });
    } finally {
      setSubmitting(false);
    }
  };

  const handleRevoke = async () => {
    setShowRevokeModal(false);
    setRevoking(true);
    try {
      await storefrontApi.revokePaymentConfig();
      setConfig({ configured: false, provider: 'razorpay' });
      toast.info('Payment credentials revoked. Checkout is disabled until new credentials are provided.');
    } catch (err: any) {
      const errorMsg = err.response?.data?.error || 'Failed to revoke credentials';
      toast.error(errorMsg, { toastId: `payment-config-revoke-${errorMsg}` });
    } finally {
      setRevoking(false);
    }
  };

  if (loading) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[500px]">
        <div className="w-10 h-10 border-4 border-primary-600/30 border-t-primary-600 rounded-full animate-spin mb-4" />
        <p className="text-neutral-500 text-sm">Loading payment configuration...</p>
      </div>
    );
  }

  const isConfigured = Boolean(config?.configured !== false && config?.is_active);

  return (
    <div className="max-w-4xl mx-auto space-y-8">
      {/* ── Page Header ── */}
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80">
        <div className="flex items-center gap-3 mb-2">
          <div className="w-10 h-10 bg-indigo-50 border border-indigo-100 rounded-xl flex items-center justify-center text-indigo-600">
            <CreditCard className="w-5 h-5" />
          </div>
          <div>
            <h1 className="text-2xl sm:text-3xl font-extrabold text-neutral-900 tracking-tight">
              Payment Gateway Settings
            </h1>
            <p className="text-xs sm:text-sm text-neutral-500 mt-0.5">
              Configure store Razorpay credentials for customer payments.
            </p>
          </div>
        </div>
      </div>

      {/* ── Email Verification Notice ── */}
      {!isEmailVerified && (
        <div className="bg-amber-50 border border-amber-200/80 rounded-2xl p-5 text-amber-900 flex items-start gap-3">
          <AlertTriangle className="w-5 h-5 text-amber-600 shrink-0 mt-0.5" />
          <div className="text-sm">
            <h4 className="font-semibold text-amber-950">Email Verification Required</h4>
            <p className="text-amber-800 text-xs mt-1">
              For security, you must verify your owner email address before configuring sensitive payment gateway credentials.
            </p>
          </div>
        </div>
      )}

      {/* ── Current Credentials Status Card ── */}
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-6">
        <div className="flex items-center justify-between border-b pb-4">
          <div className="flex items-center gap-3">
            <ShieldCheck className={`w-6 h-6 ${isConfigured ? 'text-emerald-600' : 'text-neutral-400'}`} />
            <div>
              <h2 className="text-lg font-bold text-neutral-900">Active Credential Status</h2>
              <p className="text-xs text-neutral-500">Platform isolation boundary status</p>
            </div>
          </div>

          <span
            className={`inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold ${
              isConfigured
                ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
                : 'bg-neutral-100 text-neutral-600 border border-neutral-300'
            }`}
          >
            <span className={`w-2 h-2 rounded-full ${isConfigured ? 'bg-emerald-500' : 'bg-neutral-400'}`} />
            {isConfigured ? 'Configured & Active' : 'Not Configured'}
          </span>
        </div>

        {isConfigured ? (
          <div className="space-y-4">
            <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
              <div className="p-4 bg-neutral-50 rounded-xl border border-neutral-200">
                <span className="block text-xs font-medium text-neutral-500">Provider</span>
                <span className="text-sm font-bold text-neutral-900 uppercase">{config?.provider || 'Razorpay'}</span>
              </div>

              <div className="p-4 bg-neutral-50 rounded-xl border border-neutral-200">
                <span className="block text-xs font-medium text-neutral-500">Environment</span>
                <span className={`text-sm font-bold capitalize ${config?.environment === 'production' ? 'text-emerald-600' : 'text-amber-600'}`}>
                  {config?.environment || 'Test'}
                </span>
              </div>

              <div className="p-4 bg-neutral-50 rounded-xl border border-neutral-200">
                <span className="block text-xs font-medium text-neutral-500">Credential Version</span>
                <span className="text-sm font-bold text-neutral-900">v{config?.version || 1}</span>
              </div>
            </div>

            <div className="p-4 bg-neutral-50 rounded-xl border border-neutral-200 flex items-center justify-between">
              <div>
                <span className="block text-xs font-medium text-neutral-500">Masked Key ID</span>
                <code className="text-sm font-mono font-bold text-neutral-800">
                  {config?.masked_key_id || '••••••••'}
                </code>
              </div>
              <Button
                variant="outline"
                onClick={() => setShowRevokeModal(true)}
                disabled={revoking}
                className="border-red-200 text-red-600 hover:bg-red-50 text-xs"
              >
                <Trash2 className="w-3.5 h-3.5 mr-1.5" />
                <span>Revoke Credentials</span>
              </Button>
            </div>
          </div>
        ) : (
          <div className="p-4 bg-neutral-50 rounded-xl border border-dashed border-neutral-300 text-center py-8">
            <p className="text-sm text-neutral-600 font-medium">No store Razorpay credentials configured yet.</p>
            <p className="text-xs text-neutral-400 mt-1">
              Add your credentials below to enable customer checkout for your store.
            </p>
          </div>
        )}
      </div>

      {/* ── Configure / Rotate Credentials Form ── */}
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-6">
        <div className="border-b pb-4">
          <h2 className="text-lg font-bold text-neutral-900 flex items-center gap-2">
            <Key className="w-5 h-5 text-primary-600" />
            <span>{isConfigured ? 'Rotate / Update Credentials' : 'Configure Razorpay Credentials'}</span>
          </h2>
          <p className="text-xs text-neutral-500 mt-1">
            Enter your Razorpay API Key, Secret, and Webhook secret from the Razorpay Dashboard.
          </p>
        </div>

        <form onSubmit={handleSave} className="space-y-5" noValidate>
          {/* Environment */}
          <div>
            <label className="block text-xs sm:text-sm font-medium text-neutral-700 mb-1.5">
              Operating Environment
            </label>
            <div className="flex gap-4">
              <label className="flex items-center gap-2 text-sm font-medium cursor-pointer">
                <input
                  type="radio"
                  name="environment"
                  value="test"
                  checked={environment === 'test'}
                  onChange={() => setEnvironment('test')}
                  className="text-primary-600 focus:ring-primary-500"
                />
                <span>Test Mode (rzp_test_...)</span>
              </label>

              <label className="flex items-center gap-2 text-sm font-medium cursor-pointer">
                <input
                  type="radio"
                  name="environment"
                  value="production"
                  checked={environment === 'production'}
                  onChange={() => setEnvironment('production')}
                  className="text-primary-600 focus:ring-primary-500"
                />
                <span>Live / Production Mode (rzp_live_...)</span>
              </label>
            </div>
          </div>

          {/* Key ID */}
          <div>
            <Input
              label="Razorpay Key ID"
              placeholder={environment === 'test' ? 'rzp_test_...' : 'rzp_live_...'}
              value={keyId}
              onChange={(e) => setKeyId(e.target.value)}
              leftIcon={<Key className="w-4 h-4 text-neutral-400" />}
              required
              disabled={!isEmailVerified}
              className="font-mono text-sm"
            />
          </div>

          {/* Key Secret (Write-Only) */}
          <div>
            <Input
              type={showKeySecret ? 'text' : 'password'}
              label="Razorpay Key Secret"
              placeholder="Enter your key secret (write-only, never revealed)"
              value={keySecret}
              onChange={(e) => setKeySecret(e.target.value)}
              leftIcon={<Lock className="w-4 h-4 text-neutral-400" />}
              rightIcon={
                <button
                  type="button"
                  onClick={() => setShowKeySecret(!showKeySecret)}
                  className="text-neutral-400 hover:text-neutral-700"
                  tabIndex={-1}
                >
                  {showKeySecret ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
                </button>
              }
              required
              disabled={!isEmailVerified}
              className="font-mono text-sm"
            />
          </div>

          {/* Webhook Secret (Write-Only) */}
          <div>
            <Input
              type={showWebhookSecret ? 'text' : 'password'}
              label="Razorpay Webhook Secret"
              placeholder="Enter your webhook secret (write-only, never revealed)"
              value={webhookSecret}
              onChange={(e) => setWebhookSecret(e.target.value)}
              leftIcon={<Webhook className="w-4 h-4 text-neutral-400" />}
              rightIcon={
                <button
                  type="button"
                  onClick={() => setShowWebhookSecret(!showWebhookSecret)}
                  className="text-neutral-400 hover:text-neutral-700"
                  tabIndex={-1}
                >
                  {showWebhookSecret ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
                </button>
              }
              required
              disabled={!isEmailVerified}
              className="font-mono text-sm"
            />
          </div>

          {/* Security Notice */}
          <div className="p-4 bg-indigo-50/60 border border-indigo-100 rounded-xl flex items-start gap-3 text-indigo-900 text-xs">
            <Info className="w-4 h-4 text-indigo-600 shrink-0 mt-0.5" />
            <p className="leading-relaxed">
              <strong>Data Secrecy Guarantee:</strong> Your Key Secret and Webhook Secret are immediately encrypted at rest using AES-256-GCM via Active Record Encryption. They are strictly write-only and are never sent back to the browser or logged.
            </p>
          </div>

          <div className="pt-2">
            <Button
              type="submit"
              disabled={submitting || !isEmailVerified}
              className="bg-gradient-to-r from-primary-600 to-accent-600 text-white font-semibold shadow-md"
            >
              <RotateCw className="w-4 h-4 mr-2" />
              <span>{submitting ? 'Encrypting & Saving...' : isConfigured ? 'Rotate Credentials' : 'Save Credentials'}</span>
            </Button>
          </div>
        </form>
      </div>

      {/* ── Revocation Confirmation Modal ── */}
      {showRevokeModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/60 backdrop-blur-sm animate-fade-in">
          <div className="bg-white rounded-3xl p-6 sm:p-8 max-w-md w-full shadow-2xl space-y-4">
            <div className="w-12 h-12 bg-red-100 rounded-2xl flex items-center justify-center text-red-600">
              <Trash2 className="w-6 h-6" />
            </div>
            <h3 className="text-xl font-bold text-neutral-900">Revoke Payment Credentials?</h3>
            <p className="text-sm text-neutral-600 leading-relaxed">
              Revoking your payment credentials will immediately disable checkout and payment processing for your storefront.
              Existing past transactions and refunds will remain safely preserved in the database.
            </p>
            <div className="flex items-center justify-end gap-3 pt-4 border-t">
              <Button variant="outline" onClick={() => setShowRevokeModal(false)}>
                Cancel
              </Button>
              <Button
                onClick={handleRevoke}
                className="bg-red-600 hover:bg-red-700 text-white"
              >
                Confirm Revocation
              </Button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
