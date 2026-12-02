import { useState, useEffect } from 'react';
import { useSearchParams } from 'react-router';
import {
  Store,
  Truck,
  Eye,
  CheckCircle,
  RotateCcw,
  Save,
  ExternalLink,
  Scale,
  ShieldCheck,
  Building2,
  Copy,
  CreditCard,
  Radio,
  Lock,
  Users,
  History,
} from 'lucide-react';
import Button from '../../components/ui/Button';
import Input from '../../components/ui/Input';
import LaunchChecklistCard from '../../components/admin/LaunchChecklistCard';
import TeamSettings from '../../components/admin/TeamSettings';
import ActivityLog from '../../components/admin/ActivityLog';
import BrandingUploader from '../../components/admin/BrandingUploader';
import { useStorefront } from '../../contexts/useStorefront';
import AdminPaymentSettings from './AdminPaymentSettings';
import { storefrontApi } from '../../api/storefront';
import { useAuth } from '../../contexts/useAuth';
import {
  EntityStructure,
  StorefrontAdminResponse,
  StorefrontLegal,
  StoreBranding,
  TaxRegistration,
} from '../../types/storefront';
import { toast } from 'react-toastify/unstyled';
import { MAX_NOTIFICATION_EMAILS, notificationEmailsError, parseEmailList } from '../../utils/emailList';
import { MAX_UNSERVICEABLE_PINCODES, parsePinList, pinListError } from '../../utils/pinList';
import { apiErrorMessage } from '../../utils/apiError';

type SettingsTab = 'store' | 'legal' | 'shipping' | 'payments' | 'team' | 'activity' | 'status';
const TABS: { id: SettingsTab; label: string; icon: typeof Store }[] = [
  { id: 'store', label: 'Store details', icon: Store },
  { id: 'legal', label: 'Legal & tax', icon: Scale },
  { id: 'shipping', label: 'Shipping & returns', icon: Truck },
  { id: 'payments', label: 'Payments', icon: CreditCard },
  { id: 'team', label: 'Team', icon: Users },
  { id: 'activity', label: 'Activity', icon: History },
  { id: 'status', label: 'Store status', icon: Radio },
];
const EDITABLE_TABS: SettingsTab[] = ['store', 'legal', 'shipping', 'payments'];


// The official GST rates (the server accepts only these).
const GST_RATES: [number, string][] = [
  [0, '0% (nil-rated / exempt goods)'],
  [0.0025, '0.25% (rough diamonds, special rate)'],
  [0.015, '1.5% (cut and polished stones, special rate)'],
  [0.03, '3% (gold, silver, jewellery)'],
  [0.05, '5%'],
  [0.18, '18%'],
  [0.4, '40%'],
];

/**
 * Store settings for the client. The visual theme (colours, fonts, layout) isn't here on purpose:
 * it's maintained by the store's developer in config/themes and applied with store:apply_theme.
 */
export default function AdminSettings() {
  const { user } = useAuth();
  const [searchParams, setSearchParams] = useSearchParams();

  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [publishing, setPublishing] = useState(false);
  const requestedTab = searchParams.get('tab') as SettingsTab | null;
  const activeTab: SettingsTab = requestedTab && TABS.some((t) => t.id === requestedTab) ? requestedTab : 'store';
  const setActiveTab = (tab: SettingsTab) => setSearchParams(tab === 'store' ? {} : { tab }, { replace: true });

  const [orgData, setOrgData] = useState<StorefrontAdminResponse['organization'] | null>(null);
  const [taxRegistration, setTaxRegistration] = useState<TaxRegistration | null>(null);

  // Form states
  const [storeName, setStoreName] = useState('');
  const [tagline, setTagline] = useState('');
  const [description, setDescription] = useState('');
  const [branding, setBranding] = useState<StoreBranding>({ logo: null, favicon: null });
  const { refetch: refetchStorefront } = useStorefront();

  // The header logo and browser icon come from the public config, so reload it after a change.
  const handleBrandingChange = (next: StoreBranding) => {
    setBranding(next);
    refetchStorefront();
  };

  const [contact, setContact] = useState({
    email: '',
    phone: '',
    address: '',
  });

  const [legal, setLegal] = useState<StorefrontLegal>({
    legal_entity_name: '',
    entity_structure: 'sole_proprietorship',
    registration_number: '',
    gstin: '',
    gst_exempt: false,
    registered_address: '',
    customer_support_email: '',
    customer_support_phone: '',
    grievance_officer: {
      name: '',
      designation: 'Consumer Grievance Redressal Officer',
      email: '',
      phone: '',
      address: '',
    },
  });

  const [businessSettings, setBusinessSettings] = useState({
    shipping_flat_rate: 50,
    free_shipping_threshold: 999,
    remote_surcharge: 100,
    tax_rate: 0.18,
    prices_include_tax: true,
    gst_state: '',
    shipping_tax_method: 'highest_rate',
    invoice_prefix: 'INV',
    credit_note_prefix: 'CN',
    return_window_days: 14,
    standard_delivery_days: '',
    remote_delivery_days: '',
    cod_enabled: false,
    // Rupees as typed; empty means no limit.
    cod_max_order_value: '',
    // Email each customer once, a week after delivery, asking them to review their order.
    review_requests_enabled: true,
  });

  // Staff who get new-order, payment-review and return emails, edited as one comma-separated field.
  const [notificationEmails, setNotificationEmails] = useState('');
  const [blockedPins, setBlockedPins] = useState('');

  const [showUnpublishModal, setShowUnpublishModal] = useState(false);

  // Load initial settings
  const loadSettings = async () => {
    setLoading(true);
    try {
      const adminConfig = await storefrontApi.getAdminConfig();

      if (adminConfig) {
        setOrgData(adminConfig.organization);
        setTaxRegistration(adminConfig.tax_registration || null);
        setStoreName(adminConfig.storefront_config?.store_name || adminConfig.organization.name || '');
        setTagline(adminConfig.storefront_config?.tagline || '');
        setDescription(adminConfig.storefront_config?.description || '');
        setBranding(adminConfig.branding ?? { logo: null, favicon: null });

        if (adminConfig.storefront_config?.contact) {
          setContact({
            email: adminConfig.storefront_config.contact.email || '',
            phone: adminConfig.storefront_config.contact.phone || '',
            address: adminConfig.storefront_config.contact.address || '',
          });
        }
        if (adminConfig.storefront_config?.legal) {
          const leg = adminConfig.storefront_config.legal;
          setLegal({
            legal_entity_name: leg.legal_entity_name || '',
            entity_structure: leg.entity_structure || 'sole_proprietorship',
            registration_number: leg.registration_number || '',
            gstin: leg.gstin || '',
            gst_exempt: Boolean(leg.gst_exempt),
            registered_address: leg.registered_address || '',
            customer_support_email: leg.customer_support_email || '',
            customer_support_phone: leg.customer_support_phone || '',
            grievance_officer: {
              name: leg.grievance_officer?.name || '',
              designation: leg.grievance_officer?.designation || 'Consumer Grievance Redressal Officer',
              email: leg.grievance_officer?.email || '',
              phone: leg.grievance_officer?.phone || '',
              address: leg.grievance_officer?.address || '',
            },
          });
        }
        if (adminConfig.business_settings) {
          setBusinessSettings({
            shipping_flat_rate: Number(adminConfig.business_settings.shipping_flat_rate ?? 50),
            free_shipping_threshold: Number(adminConfig.business_settings.free_shipping_threshold ?? 999),
            remote_surcharge: Number(adminConfig.business_settings.remote_surcharge ?? 100),
            tax_rate: Number(adminConfig.business_settings.tax_rate ?? 0.18),
            prices_include_tax: adminConfig.business_settings.prices_include_tax !== false,
            gst_state: adminConfig.business_settings.gst_state || '',
            shipping_tax_method: adminConfig.business_settings.shipping_tax_method || 'highest_rate',
            invoice_prefix: adminConfig.business_settings.invoice_prefix || 'INV',
            credit_note_prefix: adminConfig.business_settings.credit_note_prefix || 'CN',
            return_window_days: Number(adminConfig.business_settings.return_window_days ?? 14),
            standard_delivery_days: adminConfig.business_settings.standard_delivery_days || '',
            remote_delivery_days: adminConfig.business_settings.remote_delivery_days || '',
            cod_enabled: [true, 'true'].includes(adminConfig.business_settings.cod_enabled as boolean | string),
            cod_max_order_value: adminConfig.business_settings.cod_max_order_value
              ? String(adminConfig.business_settings.cod_max_order_value)
              : '',
            review_requests_enabled: ![false, 'false'].includes(adminConfig.business_settings.review_requests_enabled as boolean | string),
          });
          setNotificationEmails((adminConfig.business_settings.order_notification_emails || []).join(', '));
          setBlockedPins((adminConfig.business_settings.unserviceable_pincodes || []).join(', '));
        }
      }
    } catch (err: unknown) {
      const errorMsg = apiErrorMessage(err, 'Failed to load storefront settings');
      toast.error(errorMsg, { toastId: `storefront-load-${errorMsg}` });
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    loadSettings();
  }, []);

  const isLegalConfigured = Boolean(
    (
      (legal.legal_entity_name?.trim() || storeName.trim()) &&
      (legal.registered_address?.trim() || contact.address.trim()) &&
      (legal.customer_support_email?.trim() || contact.email.trim() || legal.customer_support_phone?.trim() || contact.phone.trim()) &&
      legal.grievance_officer?.name?.trim() &&
      (legal.grievance_officer?.email?.trim() || legal.customer_support_email?.trim() || contact.email.trim()) &&
      (
        !['private_limited_company', 'public_limited_company', 'limited_liability_partnership'].includes(legal.entity_structure || '') ||
        Boolean(legal.registration_number?.trim())
      )
    )
  );

  // Save Settings
  const handleSave = async () => {
    const emailsError = notificationEmailsError(notificationEmails);
    if (emailsError) {
      toast.error(`Order notification emails: ${emailsError}`, { toastId: 'settings-notification-emails' });
      setActiveTab('store');
      return;
    }
    const pinsError = pinListError(blockedPins);
    if (pinsError) {
      toast.error(`PIN codes we can't deliver to: ${pinsError}`, { toastId: 'settings-blocked-pins' });
      setActiveTab('shipping');
      return;
    }
    setSaving(true);
    try {
      const payload = {
        name: storeName.trim(),
        storefront_config: {
          store_name: storeName.trim(),
          tagline: tagline.trim(),
          description: description.trim(),
          contact: {
            email: contact.email.trim() || undefined,
            phone: contact.phone.trim() || undefined,
            address: contact.address.trim() || undefined,
          },
          legal: {
            legal_entity_name: legal.legal_entity_name?.trim() || undefined,
            entity_structure: legal.entity_structure || 'sole_proprietorship',
            registration_number: legal.registration_number?.trim() || undefined,
            gstin: legal.gstin?.trim() || undefined,
            gst_exempt: Boolean(legal.gst_exempt),
            registered_address: legal.registered_address?.trim() || undefined,
            customer_support_email: legal.customer_support_email?.trim() || undefined,
            customer_support_phone: legal.customer_support_phone?.trim() || undefined,
            grievance_officer: {
              name: legal.grievance_officer?.name?.trim() || undefined,
              designation: legal.grievance_officer?.designation?.trim() || 'Consumer Grievance Redressal Officer',
              email: legal.grievance_officer?.email?.trim() || undefined,
              phone: legal.grievance_officer?.phone?.trim() || undefined,
              address: legal.grievance_officer?.address?.trim() || undefined,
            },
          },
        },
        business_settings: {
          ...businessSettings,
          cod_max_order_value: businessSettings.cod_max_order_value.trim(),
          order_notification_emails: parseEmailList(notificationEmails),
          unserviceable_pincodes: parsePinList(blockedPins),
          standard_delivery_days: businessSettings.standard_delivery_days.trim(),
          remote_delivery_days: businessSettings.remote_delivery_days.trim(),
        },
      };

      const updated = await storefrontApi.updateAdminConfig(payload);
      setOrgData(updated.organization);
      if (updated.tax_registration) setTaxRegistration(updated.tax_registration);
      toast.success('Settings saved');
    } catch (err: unknown) {
      const errorMsg = apiErrorMessage(err, 'Failed to update storefront configuration');
      toast.error(errorMsg, { toastId: `storefront-save-${errorMsg}` });
    } finally {
      setSaving(false);
    }
  };

  // Publication controls
  const handlePublish = async () => {
    if (!user?.emailVerified) {
      toast.error('Email verification required before publishing your storefront.', { toastId: 'storefront-publish-unverified' });
      return;
    }

    if (!isLegalConfigured) {
      toast.error('Complete your legal details (Legal & tax tab) before publishing.', { toastId: 'storefront-publish-unconfigured-legal' });
      setActiveTab('legal');
      return;
    }

    setPublishing(true);
    try {
      const res = await storefrontApi.publishStore();
      setOrgData((prev) => prev ? { ...prev, status: 'published' } : prev);
      toast.success(res.message || 'Store is now live and published to the public!');
    } catch (err: unknown) {
      const errorMsg = apiErrorMessage(err, 'Failed to publish store. Check prerequisites.');
      toast.error(errorMsg, { toastId: `storefront-publish-${errorMsg}` });
    } finally {
      setPublishing(false);
    }
  };

  const handleUnpublish = async () => {
    setShowUnpublishModal(false);
    setPublishing(true);
    try {
      const res = await storefrontApi.unpublishStore();
      setOrgData((prev) => prev ? { ...prev, status: 'draft' } : prev);
      toast.info(res.message || 'Storefront returned to draft mode. Public access is disabled.');
    } catch (err: unknown) {
      const errorMsg = apiErrorMessage(err, 'Failed to unpublish store');
      toast.error(errorMsg, { toastId: `storefront-unpublish-${errorMsg}` });
    } finally {
      setPublishing(false);
    }
  };

  const isEmailVerified = Boolean(user?.emailVerified);
  const isPublished = orgData?.status === 'published';

  if (loading) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[500px]">
        <div className="w-10 h-10 border-4 border-primary-600/30 border-t-primary-600 rounded-full animate-spin mb-4" />
        <p className="text-neutral-500 text-sm">Loading settings...</p>
      </div>
    );
  }

  const isEditableTab = EDITABLE_TABS.includes(activeTab);

  return (
    <div className="max-w-6xl mx-auto space-y-8">
      {/* ── Header ── */}
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 flex flex-col md:flex-row md:items-center justify-between gap-6">
        <div>
          <div className="flex items-center gap-3 mb-2">
            <h1 className="text-2xl sm:text-3xl font-extrabold text-neutral-900 tracking-tight">Settings</h1>
            <span
              className={`inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold ${
                isPublished
                  ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
                  : 'bg-amber-50 text-amber-700 border border-amber-200'
              }`}
            >
              <span className={`w-2 h-2 rounded-full ${isPublished ? 'bg-emerald-500' : 'bg-amber-500 animate-pulse'}`} />
              {isPublished ? 'Published' : 'Draft'}
            </span>
          </div>
          <p className="text-sm text-neutral-500">Store details, legal and tax, shipping, payments, your team, the activity log and store status.</p>
        </div>

        <div className="flex items-center flex-wrap gap-3">
          <a
            href="/"
            target="_blank"
            rel="noreferrer"
            className="inline-flex items-center gap-2 px-4 py-2.5 bg-neutral-100 hover:bg-neutral-200 text-neutral-700 text-sm font-semibold rounded-xl transition-colors border border-neutral-300"
          >
            <Eye className="w-4 h-4" />
            <span>View store</span>
            <ExternalLink className="w-3.5 h-3.5 opacity-60" />
          </a>
          {isEditableTab && (
            <Button
              onClick={handleSave}
              disabled={saving}
              className="bg-gradient-to-r from-primary-600 to-accent-600 hover:opacity-95 text-white shadow-md"
            >
              <Save className="w-4 h-4 mr-2" />
              <span>{saving ? 'Saving...' : 'Save changes'}</span>
            </Button>
          )}
        </div>
      </div>

      {/* ── Tabs ── */}
      <div role="tablist" className="flex overflow-x-auto border-b border-neutral-200 gap-2 pb-px scrollbar-hide">
        {TABS.map((tab) => {
          const Icon = tab.icon;
          const isActive = activeTab === tab.id;
          return (
            <button
              key={tab.id}
              role="tab"
              aria-selected={isActive}
              onClick={() => setActiveTab(tab.id)}
              className={`flex items-center gap-2 px-5 py-3 text-sm font-semibold rounded-t-xl transition-all whitespace-nowrap border-b-2 ${
                isActive
                  ? 'border-primary-600 text-primary-600 bg-white shadow-sm'
                  : 'border-transparent text-neutral-500 hover:text-neutral-900 hover:bg-neutral-50'
              }`}
            >
              <Icon className="w-4 h-4" />
              <span>{tab.label}</span>
            </button>
          );
        })}
      </div>

      {/* ── Store details: brand ── */}
      {activeTab === 'store' && (
        <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-6">
          <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Brand Identity</h2>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
            <div>
              <Input
                label="Store Name"
                value={storeName}
                onChange={(e) => setStoreName(e.target.value)}
                required
                placeholder="My Store Name"
              />
              <p className="text-xs text-neutral-400 mt-1">Displayed in the store header, SEO tags, and order receipts.</p>
            </div>

            <div className="md:col-span-2">
              <Input
                label="Tagline"
                value={tagline}
                onChange={(e) => setTagline(e.target.value)}
                placeholder="e.g. Modern Fashion and High-Performance Gear"
              />
            </div>

            <div className="md:col-span-2 flex flex-col gap-1.5">
              <label className="text-xs sm:text-sm font-medium text-neutral-700">Store Description</label>
              <textarea
                value={description}
                onChange={(e) => setDescription(e.target.value)}
                rows={3}
                placeholder="Briefly describe your store for customers and search engines..."
                className="w-full px-4 py-2.5 text-sm rounded-xl border border-neutral-300 focus:outline-none focus:ring-2 focus:ring-primary-500 focus:border-transparent transition-all"
              />
            </div>

            {/* Uploaded on their own (not with Save changes), so they take effect immediately. */}
            <div className="md:col-span-2 space-y-4">
              <BrandingUploader asset="logo" branding={branding} onChange={handleBrandingChange} />
              <BrandingUploader asset="favicon" branding={branding} onChange={handleBrandingChange} />
            </div>
          </div>
        </div>
      )}

      {/* ── Store details: contact ── */}
      {activeTab === 'store' && (
        <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-6">
          <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Public Storefront Contact</h2>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
            <div>
              <Input
                label="Customer Support Email"
                type="email"
                value={contact.email}
                onChange={(e) => setContact({ ...contact, email: e.target.value })}
                placeholder="support@yourdomain.com"
                helperText="Shown in your store's footer and Contact page, and used for customer emails (replies come here). If left empty, the customer-care email under Legal & tax is used."
              />
            </div>
            <div>
              <Input
                label="Phone Number"
                type="tel"
                value={contact.phone}
                onChange={(e) => setContact({ ...contact, phone: e.target.value })}
                placeholder="+91 98765 43210"
              />
            </div>
            <div className="md:col-span-2">
              <Input
                label="Physical / Registered Address"
                value={contact.address}
                onChange={(e) => setContact({ ...contact, address: e.target.value })}
                placeholder="123 Commerce Park, Suite 400, Mumbai, India"
              />
            </div>
          </div>
        </div>
      )}

      {/* ── Store details: order notifications (staff emails) ── */}
      {activeTab === 'store' && (
        <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-4">
          <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Order notifications</h2>
          <Input
            label="Order notification emails"
            value={notificationEmails}
            onChange={(e) => setNotificationEmails(e.target.value)}
            placeholder="orders@yourdomain.com, owner@yourdomain.com"
            error={notificationEmailsError(notificationEmails) || undefined}
            helperText={`Who gets an email for every new order, payment that needs review, and return request. Up to ${MAX_NOTIFICATION_EMAILS} addresses, separated by commas. If left empty, they go to the Customer Support Email.`}
          />
          <label className="flex items-start gap-3 text-sm font-medium text-neutral-800">
            <input
              type="checkbox"
              checked={businessSettings.review_requests_enabled}
              onChange={(e) => setBusinessSettings({ ...businessSettings, review_requests_enabled: e.target.checked })}
              className="mt-0.5 h-4 w-4 rounded border-neutral-300"
            />
            <span>
              Ask customers to review their order
              <span className="block text-xs font-normal text-neutral-500 mt-0.5">
                One email a week after delivery, to every customer, with a link that needs no sign-in. Nothing is offered in return, and orders being returned are skipped.
              </span>
            </span>
          </label>
        </div>
      )}

      {/* ── Shipping & returns ── */}
      {activeTab === 'shipping' && (
        <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-6">
          <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Shipping & returns</h2>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
            <div>
              <Input
                type="number"
                label="Shipping flat rate (₹)"
                value={businessSettings.shipping_flat_rate}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, shipping_flat_rate: parseFloat(e.target.value) || 0 })
                }
                min={0}
                step={1}
              />
            </div>
            <div>
              <Input
                type="number"
                label="Free shipping above (₹)"
                value={businessSettings.free_shipping_threshold}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, free_shipping_threshold: parseFloat(e.target.value) || 0 })
                }
                min={0}
                step={1}
              />
            </div>
            <div>
              <Input
                type="number"
                label="Return window (days)"
                value={businessSettings.return_window_days}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, return_window_days: parseInt(e.target.value, 10) || 0 })
                }
                min={0}
                max={90}
                step={1}
              />
            </div>
            <div>
              <Input
                label="Standard delivery time"
                value={businessSettings.standard_delivery_days}
                onChange={(e) => setBusinessSettings({ ...businessSettings, standard_delivery_days: e.target.value })}
                placeholder="3-5 business days"
                maxLength={40}
                helperText="Shown on product pages and at checkout. Leave empty to use 3-5 business days."
              />
            </div>
            <div>
              <Input
                label="Remote-area delivery time"
                value={businessSettings.remote_delivery_days}
                onChange={(e) => setBusinessSettings({ ...businessSettings, remote_delivery_days: e.target.value })}
                placeholder="5-8 business days"
                maxLength={40}
                helperText="For Andaman and Nicobar Islands, Ladakh and Lakshadweep. Leave empty to use 5-8 business days."
              />
            </div>
          </div>
          <div>
            <label htmlFor="blocked-pins" className="block text-xs font-semibold text-neutral-700 mb-1.5">
              PIN codes we can't deliver to
            </label>
            <textarea
              id="blocked-pins"
              rows={3}
              value={blockedPins}
              onChange={(e) => setBlockedPins(e.target.value)}
              placeholder="560001, 7440"
              className="w-full px-3.5 py-2.5 text-sm rounded-xl border border-neutral-300 bg-white focus:outline-none focus:ring-2 focus:ring-primary-500 focus:border-transparent transition-all"
            />
            {pinListError(blockedPins) ? (
              <p className="text-xs text-red-600 mt-1">{pinListError(blockedPins)}</p>
            ) : (
              <p className="text-xs text-neutral-400 mt-1">
                You deliver everywhere in India except these. Enter a full 6-digit PIN, or the first 3 to 5 digits to rule out a whole area (7440 covers 744000 to 744099). Separate with commas or new lines. Up to {MAX_UNSERVICEABLE_PINCODES}. Customers see "we can't deliver here" on the product page and can't check out to these PINs.
              </p>
            )}
          </div>
        </div>
      )}

      {/* ── TAB 5: Legal & Compliance ── */}
      {activeTab === 'legal' && (
        <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-8">
          <div className="border-b pb-4">
            <div className="flex items-center gap-2 text-primary-600 mb-1">
              <ShieldCheck className="w-5 h-5" />
              <span className="text-xs font-bold uppercase tracking-wider">Statutory Compliance (LEGAL-01)</span>
            </div>
            <h2 className="text-lg font-bold text-neutral-900">Merchant Legal Disclosures & Identity</h2>
            <p className="text-xs text-neutral-500 mt-1">
              Statutory disclosures required by the Consumer Protection (E-Commerce) Rules, 2020 and the Digital Personal Data Protection Act, 2023.
              These verified details are published on your Terms of Service and Privacy Policy pages.
            </p>
          </div>

          {/* Section 1: Operating Entity & Structure */}
          <div className="space-y-4">
            <h3 className="text-sm font-bold text-neutral-900 flex items-center gap-2">
              <Building2 className="w-4 h-4 text-primary-600" />
              1. Operating Entity & Commercial Registration
            </h3>

            <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
              <div>
                <label className="block text-xs font-semibold text-neutral-700 mb-1.5">
                  Legal Entity Structure <span className="text-red-500">*</span>
                </label>
                <select
                  value={legal.entity_structure || 'sole_proprietorship'}
                  onChange={(e) => setLegal({ ...legal, entity_structure: e.target.value as EntityStructure })}
                  className="w-full px-3.5 py-2.5 text-sm rounded-xl border border-neutral-300 bg-white focus:outline-none focus:ring-2 focus:ring-primary-500 focus:border-transparent transition-all"
                >
                  <option value="sole_proprietorship">Sole Proprietorship (Individual / Merchant Owned)</option>
                  <option value="partnership">Partnership Firm (Indian Partnership Act, 1932)</option>
                  <option value="limited_liability_partnership">Limited Liability Partnership (LLP)</option>
                  <option value="private_limited_company">Private Limited Company (Companies Act, 2013)</option>
                  <option value="public_limited_company">Public Limited Company (Companies Act, 2013)</option>
                  <option value="other">Other Entity Structure</option>
                </select>
                <p className="text-xs text-neutral-400 mt-1">
                  Determines statutory identification requirements and tax audit retention periods.
                </p>
              </div>

              <div>
                <Input
                  label="Registered Legal Entity / Trade Name"
                  required
                  value={legal.legal_entity_name || ''}
                  onChange={(e) => setLegal({ ...legal, legal_entity_name: e.target.value })}
                  placeholder="e.g. Carty Retail Private Limited or Abdul Rahman Enterprises"
                  helperText="Statutory business name registered with government authorities."
                />
              </div>

              <div className="md:col-span-2">
                <Input
                  label={
                    ['private_limited_company', 'public_limited_company'].includes(legal.entity_structure || '')
                      ? 'Corporate Identification Number (CIN) *'
                      : legal.entity_structure === 'limited_liability_partnership'
                      ? 'LLP Identification Number (LLPIN) *'
                      : 'Commercial Registration Identifier (Udyam / MSME / Trade License / Optional)'
                  }
                  value={legal.registration_number || ''}
                  onChange={(e) => setLegal({ ...legal, registration_number: e.target.value.toUpperCase() })}
                  placeholder={
                    ['private_limited_company', 'public_limited_company'].includes(legal.entity_structure || '')
                      ? 'e.g. U74999MH2023PTC123456'
                      : legal.entity_structure === 'limited_liability_partnership'
                      ? 'e.g. AAA-1234'
                      : 'e.g. UDYAM-MH-01-0000000 or Registration Number'
                  }
                  helperText={
                    ['private_limited_company', 'public_limited_company'].includes(legal.entity_structure || '')
                      ? 'Mandatory for incorporated companies under Section 128 of the Companies Act, 2013.'
                      : legal.entity_structure === 'limited_liability_partnership'
                      ? 'Mandatory for LLPs under Section 34 of the Limited Liability Partnership Act, 2008.'
                      : 'Optional for unregistered sole proprietorships; specify if registered under MSME or local authorities.'
                  }
                />
              </div>
            </div>
          </div>

          {/* Section 2: Taxation & GST */}
          <div className="space-y-4 pt-4 border-t">
            <h3 className="text-sm font-bold text-neutral-900">2. Indirect Taxation & GST Identification</h3>

            <div className="space-y-4">
              <label className="flex items-start gap-3 p-3.5 rounded-xl border border-neutral-200 bg-neutral-50/60 cursor-pointer hover:bg-neutral-50 transition-colors">
                <input
                  type="checkbox"
                  checked={Boolean(legal.gst_exempt)}
                  onChange={(e) => setLegal({ ...legal, gst_exempt: e.target.checked })}
                  className="mt-0.5 rounded border-neutral-300 text-primary-600 focus:ring-primary-500 w-4 h-4"
                />
                <div className="text-xs space-y-0.5">
                  <span className="font-semibold text-neutral-900">
                    Business is exempt from GST registration
                  </span>
                  <p className="text-neutral-500">
                    Check if annual turnover is below mandatory statutory thresholds (₹40 Lakhs for goods / ₹20 Lakhs for services in India) or exempt under Sections 23/24 of CGST Act.
                  </p>
                </div>
              </label>

              {!legal.gst_exempt && (
                <div>
                  <Input
                    label="Goods and Services Tax Identification Number (GSTIN)"
                    value={legal.gstin || ''}
                    onChange={(e) => setLegal({ ...legal, gstin: e.target.value.toUpperCase() })}
                    placeholder="15-character GSTIN, e.g. 29ABCDE1234F1Z5"
                    helperText="15-character alphanumeric GSTIN used for tax invoice compliance and audit defense."
                  />
                </div>
              )}
            </div>
          </div>

          {/* Section 3: Registered Office Address */}
          <div className="space-y-4 pt-4 border-t">
            <div className="flex items-center justify-between">
              <h3 className="text-sm font-bold text-neutral-900">3. Registered Office Physical Address</h3>
              {contact.address && (
                <button
                  type="button"
                  onClick={() => setLegal({ ...legal, registered_address: contact.address })}
                  className="text-xs text-primary-600 hover:text-primary-700 font-semibold inline-flex items-center gap-1"
                >
                  <Copy className="w-3.5 h-3.5" />
                  <span>Copy from Contact Address</span>
                </button>
              )}
            </div>

            <div>
              <Input
                label="Registered Office Address"
                value={legal.registered_address || ''}
                onChange={(e) => setLegal({ ...legal, registered_address: e.target.value })}
                placeholder="Complete physical address (Street, Building/Suite, City, State, PIN Code, Country)"
                helperText="Physical address for statutory correspondence and legal jurisdiction. Do not use P.O. Box."
                required
              />
            </div>

            <div className="grid grid-cols-1 md:grid-cols-2 gap-6 pt-2">
              <div>
                <Input
                  label="Legal Contact / Customer Care Email"
                  type="email"
                  value={legal.customer_support_email || ''}
                  onChange={(e) => setLegal({ ...legal, customer_support_email: e.target.value })}
                  placeholder="legal@yourdomain.com or support@yourdomain.com"
                  helperText="Published on your legal pages. If left empty, the Customer Support Email under Store details is used."
                />
              </div>
              <div>
                <Input
                  label="Customer Care Telephone"
                  type="tel"
                  value={legal.customer_support_phone || ''}
                  onChange={(e) => setLegal({ ...legal, customer_support_phone: e.target.value })}
                  placeholder="+91 98765 43210"
                  helperText="Customer care telephone line published on legal disclosures."
                />
              </div>
            </div>
          </div>

          {/* Section 4: Grievance Redressal Officer */}
          <div className="space-y-4 pt-4 border-t">
            <div className="bg-primary-50/50 border border-primary-100 rounded-xl p-4 text-xs text-primary-950 space-y-1">
              <p className="font-semibold text-primary-900">
                Statutory Redressal Mechanism (Rule 4(4) of Consumer Protection (E-Commerce) Rules, 2020):
              </p>
              <p className="text-primary-800">
                Every e-commerce entity shall appoint a Grievance Officer and display their contact details prominently.
                Complaints must be acknowledged within <strong>48 hours</strong> and redressed within <strong>30 days</strong>.
              </p>
            </div>

            <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
              <div>
                <Input
                  label="Grievance Officer Full Name"
                  required
                  value={legal.grievance_officer?.name || ''}
                  onChange={(e) =>
                    setLegal({
                      ...legal,
                      grievance_officer: { ...(legal.grievance_officer || {}), name: e.target.value }
                    })
                  }
                  placeholder="e.g. Rajesh Kumar or Abdul Rahman"
                />
              </div>
              <div>
                <Input
                  label="Designation"
                  value={legal.grievance_officer?.designation || 'Consumer Grievance Redressal Officer'}
                  onChange={(e) =>
                    setLegal({
                      ...legal,
                      grievance_officer: { ...(legal.grievance_officer || {}), designation: e.target.value }
                    })
                  }
                  placeholder="Consumer Grievance Redressal Officer"
                />
              </div>
              <div>
                <Input
                  label="Grievance Email Address"
                  type="email"
                  required
                  value={legal.grievance_officer?.email || ''}
                  onChange={(e) =>
                    setLegal({
                      ...legal,
                      grievance_officer: { ...(legal.grievance_officer || {}), email: e.target.value }
                    })
                  }
                  placeholder="grievance@yourdomain.com"
                />
              </div>
              <div>
                <Input
                  label="Grievance Telephone"
                  type="tel"
                  value={legal.grievance_officer?.phone || ''}
                  onChange={(e) =>
                    setLegal({
                      ...legal,
                      grievance_officer: { ...(legal.grievance_officer || {}), phone: e.target.value }
                    })
                  }
                  placeholder="+91 98765 43210"
                />
              </div>
              <div className="md:col-span-2">
                <Input
                  label="Grievance Officer Physical Office Address"
                  value={legal.grievance_officer?.address || ''}
                  onChange={(e) =>
                    setLegal({
                      ...legal,
                      grievance_officer: { ...(legal.grievance_officer || {}), address: e.target.value }
                    })
                  }
                  placeholder="Leave blank to default to registered office address above"
                />
              </div>
            </div>
          </div>
        </div>
      )}


      {/* ── Legal & tax: GST and invoicing ── */}
      {activeTab === 'legal' && (
        <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-6">
          <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">GST & invoicing</h2>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
            <div>
              {taxRegistration?.source === 'gstin' && !businessSettings.gst_state?.trim() ? (
                <div>
                  <span className="block text-sm font-medium text-neutral-700 mb-1.5">GST registration state</span>
                  <div className="flex items-center gap-2 rounded-xl border border-neutral-200 bg-neutral-50 px-4 py-2.5 text-sm text-neutral-800">
                    <Lock className="w-3.5 h-3.5 text-neutral-400" />
                    {taxRegistration.seller_state}
                  </div>
                  <p className="text-xs text-neutral-500 mt-1">Taken from your GSTIN. Change the GSTIN to change it.</p>
                </div>
              ) : (
                <div>
                  <Input
                    label="GST registration state"
                    value={businessSettings.gst_state}
                    onChange={(e) => setBusinessSettings({ ...businessSettings, gst_state: e.target.value })}
                    placeholder="e.g. Karnataka"
                  />
                  <p className="text-xs text-neutral-500 mt-1">
                    {legal.gstin?.trim()
                      ? 'Must match your GSTIN. Leave empty to use the GSTIN\'s state.'
                      : 'Needed when you have no GSTIN. Same-state orders show CGST + SGST; other states show IGST.'}
                  </p>
                </div>
              )}
              {!legal.gst_exempt && !businessSettings.gst_state?.trim() && !legal.gstin?.trim() && (
                <p className="text-xs text-red-600 mt-1" role="alert">
                  Checkout is blocked until you set your GST registration state or GSTIN (or mark the store GST-exempt).
                </p>
              )}
            </div>
            <div>
              <label className="block text-sm font-medium text-neutral-700 mb-1.5" htmlFor="default-gst-rate">Default GST rate</label>
              <select
                id="default-gst-rate"
                value={String(businessSettings.tax_rate)}
                onChange={(e) => setBusinessSettings({ ...businessSettings, tax_rate: Number(e.target.value) })}
                className="w-full rounded-xl border border-neutral-300 bg-white px-4 py-2.5 text-sm"
              >
                {GST_RATES.map(([rate, label]) => (
                  <option key={rate} value={String(rate)}>{label}</option>
                ))}
                {!GST_RATES.some(([rate]) => rate === Number(businessSettings.tax_rate)) && (
                  <option value={String(businessSettings.tax_rate)}>
                    {`${Number(businessSettings.tax_rate) * 100}% (current value; no longer an official rate, choose another)`}
                  </option>
                )}
              </select>
              <p className="text-xs text-neutral-500 mt-1">Used for products without their own GST rate. Each product's rate depends on its HSN code; confirm with your CA.</p>
            </div>
            <div>
              <label className="flex items-center gap-2 text-sm font-medium text-neutral-800 mt-6">
                <input
                  type="checkbox"
                  checked={businessSettings.prices_include_tax}
                  onChange={(e) =>
                    setBusinessSettings({ ...businessSettings, prices_include_tax: e.target.checked })
                  }
                />
                Product prices include GST
              </label>
              <p className="text-xs text-neutral-500 mt-1">Required for Indian consumer (B2C) stores. Untick only for B2B price lists.</p>
              {!businessSettings.prices_include_tax && (
                <p className="text-xs text-amber-800 bg-amber-50 border border-amber-200 rounded-lg px-3 py-2 mt-2" role="alert">
                  GST will be added on top of every product price, so customers pay more than the listed price. Prices shown to
                  consumers in India must include all taxes, so only do this for a business-to-business (B2B) store.
                </p>
              )}
            </div>
            <div>
              <label className="block text-sm font-medium text-neutral-800 mb-1">GST on shipping (mixed-rate carts)</label>
              <select
                value={businessSettings.shipping_tax_method}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, shipping_tax_method: e.target.value })
                }
                className="w-full rounded-lg border border-neutral-300 px-3 py-2 text-sm"
              >
                <option value="highest_rate">Highest item rate (conservative)</option>
                <option value="proportional">Split across items by value</option>
              </select>
              <p className="text-xs text-neutral-500 mt-1">Confirm the right treatment with your tax advisor.</p>
            </div>
            {([
              ['invoice_prefix', 'Invoice number prefix', 'INV', 'Invoices are numbered like INV/26-27/000001 and restart each April.'],
              ['credit_note_prefix', 'Credit note prefix', 'CN', 'Credit notes for refunds are numbered like CN/26-27/0000001.'],
            ] as const).map(([key, label, placeholder, help]) => {
              const locked = Boolean(taxRegistration?.locked_prefixes.includes(key));
              return (
                <div key={key}>
                  <Input
                    label={label}
                    value={businessSettings[key]}
                    disabled={locked}
                    onChange={(e) =>
                      setBusinessSettings({ ...businessSettings, [key]: e.target.value.replace(/[^A-Za-z0-9]/g, '').slice(0, 4).toUpperCase() })
                    }
                    placeholder={placeholder}
                  />
                  <p className="text-xs text-neutral-500 mt-1">
                    {locked
                      ? `Locked for ${taxRegistration?.fiscal_year}: documents have already been issued in this series. It can change from 1 April.`
                      : help}
                  </p>
                </div>
              );
            })}
          </div>
        </div>
      )}

      {/* ── Payments: cash on delivery, and the read-only Razorpay status (keys are deployment configuration) ── */}
      {activeTab === 'payments' && (
        <div className="space-y-8">
          <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-5">
            <div className="border-b pb-3">
              <h2 className="text-lg font-bold text-neutral-900">Cash on delivery</h2>
              <p className="text-xs text-neutral-500 mt-1">
                Customers pay the courier in cash when the parcel arrives. Orders are confirmed when they're placed, and
                marked paid when you mark them delivered. If the courier brings a parcel back, mark it "Returned by courier"
                on the order.
              </p>
            </div>
            <label className="flex items-center gap-3 text-sm font-medium text-neutral-800">
              <input
                type="checkbox"
                checked={businessSettings.cod_enabled}
                onChange={(e) => setBusinessSettings({ ...businessSettings, cod_enabled: e.target.checked })}
                className="h-4 w-4 rounded border-neutral-300"
              />
              Offer cash on delivery at checkout (deliveries in India)
            </label>
            <div className="max-w-xs">
              <Input
                type="number"
                label="Largest cash-on-delivery order (₹)"
                value={businessSettings.cod_max_order_value}
                onChange={(e) => setBusinessSettings({ ...businessSettings, cod_max_order_value: e.target.value })}
                min={1}
                step={1}
                disabled={!businessSettings.cod_enabled}
                helperText="Orders above this must be paid online. Leave empty for no limit."
              />
            </div>
          </div>
          <AdminPaymentSettings embedded />
        </div>
      )}

      {/* ── Team: invite owners and staff ── */}
      {activeTab === 'team' && <TeamSettings />}

      {/* ── Activity log ── */}
      {activeTab === 'activity' && <ActivityLog />}

      {/* ── Store status ── */}
      {activeTab === 'status' && (
        <div className="space-y-6">
          <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 flex flex-col sm:flex-row sm:items-center justify-between gap-4">
            <div>
              <h2 className="text-lg font-bold text-neutral-900">{isPublished ? 'Your store is published' : 'Your store is in draft'}</h2>
              <p className="text-sm text-neutral-500 mt-1">
                {isPublished
                  ? 'Customers can browse and place orders.'
                  : 'The storefront isn\'t open to the public and orders are refused until you publish.'}
              </p>
              {!isPublished && !isEmailVerified && (
                <p className="text-xs text-amber-700 mt-2">Verify your email address to publish.</p>
              )}
            </div>
            {isPublished ? (
              <Button
                variant="outline"
                onClick={() => setShowUnpublishModal(true)}
                disabled={publishing}
                className="border-amber-300 text-amber-700 hover:bg-amber-50"
              >
                <RotateCcw className="w-4 h-4 mr-2" />
                <span>Return to draft</span>
              </Button>
            ) : (
              <Button
                onClick={handlePublish}
                disabled={publishing || !isEmailVerified}
                className="bg-emerald-600 hover:bg-emerald-700 text-white shadow-md shadow-emerald-600/20"
              >
                <CheckCircle className="w-4 h-4 mr-2" />
                <span>{publishing ? 'Publishing...' : 'Publish store'}</span>
              </Button>
            )}
          </div>
          <LaunchChecklistCard />
        </div>
      )}

      {/* ── Bottom Save Action Bar ── */}
      {isEditableTab && (
      <div className="bg-white rounded-2xl p-4 sm:p-6 shadow-sm border border-neutral-200 flex items-center justify-between">
        <span className="text-xs sm:text-sm text-neutral-500">
          Changes will take effect immediately upon saving.
        </span>
        <Button
          onClick={handleSave}
          disabled={saving}
          className="bg-gradient-to-r from-primary-600 to-accent-600 text-white font-semibold shadow-md"
        >
          <Save className="w-4 h-4 mr-2" />
          <span>{saving ? 'Saving...' : 'Save changes'}</span>
        </Button>
      </div>
      )}

      {/* ── Return to Draft Confirmation Modal ── */}
      {showUnpublishModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/60 backdrop-blur-sm animate-fade-in">
          <div className="bg-white rounded-3xl p-6 sm:p-8 max-w-md w-full shadow-2xl space-y-4">
            <div className="w-12 h-12 bg-amber-100 rounded-2xl flex items-center justify-center text-amber-600">
              <RotateCcw className="w-6 h-6" />
            </div>
            <h3 className="text-xl font-bold text-neutral-900">Return Storefront to Draft?</h3>
            <p className="text-sm text-neutral-600 leading-relaxed">
              Returning your storefront to draft mode will immediately prevent public visitors from viewing your store or placing new orders.
              All existing orders, customers, and payment records remain completely preserved.
            </p>
            <div className="flex items-center justify-end gap-3 pt-4 border-t">
              <Button variant="outline" onClick={() => setShowUnpublishModal(false)}>
                Cancel
              </Button>
              <Button
                onClick={handleUnpublish}
                className="bg-amber-600 hover:bg-amber-700 text-white"
              >
                Confirm Return to Draft
              </Button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
