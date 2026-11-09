import { useState, useEffect } from 'react';
import {
  Store,
  Palette,
  Type,
  Mail,
  Truck,
  Eye,
  CheckCircle,
  AlertTriangle,
  RotateCcw,
  Save,
  Radio,
  ExternalLink,
  Scale,
  ShieldCheck,
  Building2,
  Copy
} from 'lucide-react';
import Button from '../../components/ui/Button';
import Input from '../../components/ui/Input';
import { storefrontApi } from '../../api/storefront';
import { useAuth } from '../../contexts/AuthContext';
import {
  StorefrontAdminResponse,
  StorefrontTheme,
  PaymentConfigData,
  StorefrontLegal,
  StorefrontConfig
} from '../../types/storefront';
import { toast } from 'react-toastify';

const ALLOWED_THEMES: { id: StorefrontTheme; name: string; description: string }[] = [
  { id: 'modern', name: 'Modern', description: 'Clean lines, bold typography, vibrant gradient accents' },
  { id: 'classic', name: 'Classic', description: 'Timeless luxury and balanced serif headers' },
  { id: 'minimal', name: 'Minimal', description: 'Spacious monochrome aesthetics focusing purely on photography' },
  { id: 'vibrant', name: 'Vibrant', description: 'Playful color pops and energetic rounded geometry' },
];

const ALLOWED_FONTS = ['Inter', 'Outfit', 'Roboto', 'Poppins', 'Playfair Display'];
const ALLOWED_HEADING_FONTS = ['Outfit', 'Inter', 'Playfair Display', 'Poppins', 'Roboto'];

export default function AdminStorefrontSettings() {
  const { user } = useAuth();

  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [publishing, setPublishing] = useState(false);
  const [activeTab, setActiveTab] = useState<'branding' | 'appearance' | 'contact' | 'business' | 'legal'>('branding');

  const [orgData, setOrgData] = useState<StorefrontAdminResponse['organization'] | null>(null);
  const [storefrontConfig, setStorefrontConfig] = useState<StorefrontConfig | null>(null);
  const [paymentConfig, setPaymentConfig] = useState<PaymentConfigData | null>(null);

  // Form states
  const [storeName, setStoreName] = useState('');
  const [tagline, setTagline] = useState('');
  const [description, setDescription] = useState('');
  const [logoUrl, setLogoUrl] = useState('');
  const [faviconUrl, setFaviconUrl] = useState('');

  const [theme, setTheme] = useState<StorefrontTheme>('modern');
  const [fontFamily, setFontFamily] = useState('Inter');
  const [headingFont, setHeadingFont] = useState('Outfit');
  const [colors, setColors] = useState({
    primary: '#7c3aed',
    accent: '#ec4899',
    secondary: '#14b8a6',
    neutral: '#171717',
  });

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
    tax_name: 'GST (18%)',
    prices_include_tax: true,
    gst_state: '',
    shipping_tax_method: 'highest_rate',
    invoice_prefix: 'INV',
    return_window_days: 14,
  });

  const [showUnpublishModal, setShowUnpublishModal] = useState(false);

  // Load initial settings
  const loadSettings = async () => {
    setLoading(true);
    try {
      const [adminConfig, paymentRes] = await Promise.all([
        storefrontApi.getAdminConfig(),
        storefrontApi.getPaymentConfig().catch(() => null),
      ]);

      if (adminConfig) {
        setOrgData(adminConfig.organization);
        setStorefrontConfig(adminConfig.storefront_config || null);
        setStoreName(adminConfig.storefront_config?.store_name || adminConfig.organization.name || '');
        setTagline(adminConfig.storefront_config?.tagline || '');
        setDescription(adminConfig.storefront_config?.description || '');
        setLogoUrl(adminConfig.storefront_config?.logo_url || '');
        setFaviconUrl(adminConfig.storefront_config?.favicon_url || '');

        if (adminConfig.storefront_config?.theme) {
          setTheme(adminConfig.storefront_config.theme);
        }
        if (adminConfig.storefront_config?.typography) {
          setFontFamily(adminConfig.storefront_config.typography.font_family || 'Inter');
          setHeadingFont(adminConfig.storefront_config.typography.heading_font || 'Outfit');
        }
        if (adminConfig.storefront_config?.colors) {
          setColors({
            primary: adminConfig.storefront_config.colors.primary || '#7c3aed',
            accent: adminConfig.storefront_config.colors.accent || '#ec4899',
            secondary: adminConfig.storefront_config.colors.secondary || '#14b8a6',
            neutral: adminConfig.storefront_config.colors.neutral || '#171717',
          });
        }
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
            tax_name: adminConfig.business_settings.tax_name || 'GST (18%)',
            prices_include_tax: adminConfig.business_settings.prices_include_tax !== false,
            gst_state: adminConfig.business_settings.gst_state || '',
            shipping_tax_method: adminConfig.business_settings.shipping_tax_method || 'highest_rate',
            invoice_prefix: adminConfig.business_settings.invoice_prefix || 'INV',
            return_window_days: Number(adminConfig.business_settings.return_window_days ?? 14),
          });
        }
      }

      if (paymentRes) {
        setPaymentConfig(paymentRes);
      }
    } catch (err: any) {
      const errorMsg = err.response?.data?.error || err.message || 'Failed to load storefront settings';
      toast.error(errorMsg, { toastId: `storefront-load-${errorMsg}` });
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    loadSettings();
  }, []);

  const isLegalConfigured = Boolean(
    storefrontConfig?.legal_disclosures_configured ??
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
    setSaving(true);
    try {
      const payload = {
        name: storeName.trim(),
        storefront_config: {
          store_name: storeName.trim(),
          tagline: tagline.trim(),
          description: description.trim(),
          logo_url: logoUrl.trim() || undefined,
          favicon_url: faviconUrl.trim() || undefined,
          theme,
          typography: {
            font_family: fontFamily,
            heading_font: headingFont,
          },
          colors,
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
        business_settings: businessSettings,
      };

      const updated = await storefrontApi.updateAdminConfig(payload);
      setOrgData(updated.organization);
      setStorefrontConfig(updated.storefront_config);
      toast.success('Storefront configuration saved successfully!');
    } catch (err: any) {
      const errorMsg = err.response?.data?.error || err.response?.data?.errors?.join(', ') || err.message;
      toast.error(errorMsg || 'Failed to update storefront configuration', { toastId: `storefront-save-${errorMsg}` });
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
      toast.error('Merchant statutory legal disclosures required before publishing storefront. Please complete the Legal & Compliance tab.', { toastId: 'storefront-publish-unconfigured-legal' });
      setActiveTab('legal');
      return;
    }

    setPublishing(true);
    try {
      const res = await storefrontApi.publishStore();
      setOrgData((prev) => prev ? { ...prev, status: 'published' } : prev);
      toast.success(res.message || 'Store is now live and published to the public!');
    } catch (err: any) {
      const errorMsg = err.response?.data?.error || 'Failed to publish store. Check prerequisites.';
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
    } catch (err: any) {
      const errorMsg = err.response?.data?.error || 'Failed to unpublish store';
      toast.error(errorMsg, { toastId: `storefront-unpublish-${errorMsg}` });
    } finally {
      setPublishing(false);
    }
  };

  const isEmailVerified = Boolean(user?.emailVerified);
  const isPaymentConfigured = Boolean(paymentConfig?.configured || paymentConfig?.is_active);
  const isPublished = orgData?.status === 'published';

  if (loading) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[500px]">
        <div className="w-10 h-10 border-4 border-primary-600/30 border-t-primary-600 rounded-full animate-spin mb-4" />
        <p className="text-neutral-500 text-sm">Loading storefront settings...</p>
      </div>
    );
  }

  return (
    <div className="max-w-6xl mx-auto space-y-8">
      {/* ── Top Header & Publication Banner ── */}
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 flex flex-col md:flex-row md:items-center justify-between gap-6">
        <div>
          <div className="flex items-center gap-3 mb-2">
            <h1 className="text-2xl sm:text-3xl font-extrabold text-neutral-900 tracking-tight">
              Storefront Settings
            </h1>
            <span
              className={`inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold ${
                isPublished
                  ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
                  : 'bg-amber-50 text-amber-700 border border-amber-200'
              }`}
            >
              <span className={`w-2 h-2 rounded-full ${isPublished ? 'bg-emerald-500' : 'bg-amber-500 animate-pulse'}`} />
              {isPublished ? 'Published & Live' : 'Draft Mode'}
            </span>
          </div>
          <p className="text-sm text-neutral-500">
            Configure your brand identity, themes, typography, business policies, and publication status.
          </p>
        </div>

        {/* Action Controls */}
        <div className="flex items-center flex-wrap gap-3">
          <a
            href={`/products?preview_store_slug=${orgData?.slug || ''}`}
            target="_blank"
            rel="noreferrer"
            className="inline-flex items-center gap-2 px-4 py-2.5 bg-neutral-100 hover:bg-neutral-200 text-neutral-700 text-sm font-semibold rounded-xl transition-colors border border-neutral-300"
          >
            <Eye className="w-4 h-4" />
            <span>Preview Store</span>
            <ExternalLink className="w-3.5 h-3.5 opacity-60" />
          </a>

          {isPublished ? (
            <Button
              variant="outline"
              onClick={() => setShowUnpublishModal(true)}
              disabled={publishing}
              className="border-amber-300 text-amber-700 hover:bg-amber-50"
            >
              <RotateCcw className="w-4 h-4 mr-2" />
              <span>Return to Draft</span>
            </Button>
          ) : (
            <Button
              onClick={handlePublish}
              disabled={publishing || !isEmailVerified}
              className="bg-emerald-600 hover:bg-emerald-700 text-white shadow-md shadow-emerald-600/20"
            >
              <CheckCircle className="w-4 h-4 mr-2" />
              <span>{publishing ? 'Publishing...' : 'Publish Storefront'}</span>
            </Button>
          )}

          <Button
            onClick={handleSave}
            disabled={saving}
            className="bg-gradient-to-r from-primary-600 to-accent-600 hover:opacity-95 text-white shadow-md"
          >
            <Save className="w-4 h-4 mr-2" />
            <span>{saving ? 'Saving...' : 'Save Changes'}</span>
          </Button>
        </div>
      </div>

      {/* ── Publication Prerequisites Banner ── */}
      {!isPublished && (
        <div className="bg-amber-50 border border-amber-200/80 rounded-2xl p-5 text-amber-900">
          <div className="flex items-start gap-3">
            <AlertTriangle className="w-5 h-5 text-amber-600 shrink-0 mt-0.5" />
            <div className="space-y-1.5 text-sm flex-1">
              <h3 className="font-semibold text-amber-950">Publication Prerequisites</h3>
              <p className="text-amber-800 text-xs">
                Before your storefront can be published and made accessible to the public, ensure the following requirements are met:
              </p>
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-2 pt-2">
                <div className="flex items-center gap-2 text-xs">
                  {isEmailVerified ? (
                    <CheckCircle className="w-4 h-4 text-emerald-600 shrink-0" />
                  ) : (
                    <span className="w-4 h-4 rounded-full border border-amber-600 text-[10px] flex items-center justify-center font-bold">!</span>
                  )}
                  <span className={isEmailVerified ? 'text-emerald-800 font-medium' : 'text-amber-900 font-semibold'}>
                    Owner Email Verified {isEmailVerified ? '✓' : '(Action Required)'}
                  </span>
                </div>

                <div className="flex items-center gap-2 text-xs">
                  {isPaymentConfigured ? (
                    <CheckCircle className="w-4 h-4 text-emerald-600 shrink-0" />
                  ) : (
                    <span className="w-4 h-4 rounded-full border border-amber-600 text-[10px] flex items-center justify-center font-bold">!</span>
                  )}
                  <span className={isPaymentConfigured ? 'text-emerald-800 font-medium' : 'text-amber-900 font-medium'}>
                    Razorpay Credentials Configured {isPaymentConfigured ? '✓' : '(Recommended for direct checkout)'}
                  </span>
                </div>

                <div className="flex items-center gap-2 text-xs">
                  {isLegalConfigured ? (
                    <CheckCircle className="w-4 h-4 text-emerald-600 shrink-0" />
                  ) : (
                    <span className="w-4 h-4 rounded-full border border-amber-600 text-[10px] flex items-center justify-center font-bold">!</span>
                  )}
                  <button
                    type="button"
                    onClick={() => setActiveTab('legal')}
                    className={`text-left hover:underline ${isLegalConfigured ? 'text-emerald-800 font-medium' : 'text-amber-900 font-semibold'}`}
                  >
                    Merchant Legal Disclosures {isLegalConfigured ? '✓' : '(Action Required: Configure Identity)'}
                  </button>
                </div>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* ── Settings Tabs ── */}
      <div className="flex overflow-x-auto border-b border-neutral-200 gap-2 pb-px scrollbar-hide">
        {[
          { id: 'branding', label: 'Branding & Identity', icon: Store },
          { id: 'appearance', label: 'Theme & Typography', icon: Palette },
          { id: 'contact', label: 'Contact Information', icon: Mail },
          { id: 'legal', label: 'Legal & Compliance', icon: Scale },
          { id: 'business', label: 'Shipping & Tax Settings', icon: Truck },
        ].map((tab) => {
          const Icon = tab.icon;
          const isActive = activeTab === tab.id;
          return (
            <button
              key={tab.id}
              onClick={() => setActiveTab(tab.id as any)}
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

      {/* ── TAB 1: Branding & Identity ── */}
      {activeTab === 'branding' && (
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

            <div>
              <Input
                label="Store Slug / Identifier"
                value={orgData?.slug || ''}
                disabled
                helperText="Store slug is used for store identification and domain routing."
              />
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

            <div>
              <Input
                label="Logo Image URL"
                value={logoUrl}
                onChange={(e) => setLogoUrl(e.target.value)}
                placeholder="/logo.svg or https://your-cdn.com/logo.png"
              />
            </div>

            <div>
              <Input
                label="Favicon URL"
                value={faviconUrl}
                onChange={(e) => setFaviconUrl(e.target.value)}
                placeholder="/favicon.ico or https://your-cdn.com/favicon.png"
              />
            </div>
          </div>
        </div>
      )}

      {/* ── TAB 2: Theme & Appearance ── */}
      {activeTab === 'appearance' && (
        <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-8">
          {/* Theme Selector */}
          <div>
            <h2 className="text-lg font-bold text-neutral-900 mb-4 flex items-center gap-2">
              <Palette className="w-5 h-5 text-primary-600" />
              <span>Curated Themes</span>
            </h2>
            <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4">
              {ALLOWED_THEMES.map((th) => {
                const isSelected = theme === th.id;
                return (
                  <button
                    key={th.id}
                    type="button"
                    onClick={() => setTheme(th.id)}
                    className={`p-5 rounded-2xl border-2 text-left transition-all ${
                      isSelected
                        ? 'border-primary-600 bg-primary-50/40 shadow-sm'
                        : 'border-neutral-200 hover:border-neutral-300 bg-white'
                    }`}
                  >
                    <div className="flex items-center justify-between mb-2">
                      <span className="font-bold text-base text-neutral-900">{th.name}</span>
                      <Radio className={`w-4 h-4 ${isSelected ? 'text-primary-600' : 'text-neutral-300'}`} />
                    </div>
                    <p className="text-xs text-neutral-500 leading-relaxed">{th.description}</p>
                  </button>
                );
              })}
            </div>
          </div>

          {/* Typography */}
          <div className="border-t pt-6">
            <h2 className="text-lg font-bold text-neutral-900 mb-4 flex items-center gap-2">
              <Type className="w-5 h-5 text-primary-600" />
              <span>Typography</span>
            </h2>
            <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
              <div>
                <label className="block text-sm font-medium text-neutral-700 mb-1.5">Body Font Family</label>
                <select
                  value={fontFamily}
                  onChange={(e) => setFontFamily(e.target.value)}
                  className="w-full px-4 py-2.5 text-sm rounded-xl border border-neutral-300 focus:outline-none focus:ring-2 focus:ring-primary-500 bg-white font-medium"
                >
                  {ALLOWED_FONTS.map((font) => (
                    <option key={font} value={font}>
                      {font}
                    </option>
                  ))}
                </select>
              </div>

              <div>
                <label className="block text-sm font-medium text-neutral-700 mb-1.5">Heading Font Family</label>
                <select
                  value={headingFont}
                  onChange={(e) => setHeadingFont(e.target.value)}
                  className="w-full px-4 py-2.5 text-sm rounded-xl border border-neutral-300 focus:outline-none focus:ring-2 focus:ring-primary-500 bg-white font-medium"
                >
                  {ALLOWED_HEADING_FONTS.map((font) => (
                    <option key={font} value={font}>
                      {font}
                    </option>
                  ))}
                </select>
              </div>
            </div>
          </div>

          {/* Colors */}
          <div className="border-t pt-6">
            <h2 className="text-lg font-bold text-neutral-900 mb-4">Brand Color Palette</h2>
            <div className="grid grid-cols-1 sm:grid-cols-2 md:grid-cols-4 gap-6">
              {(['primary', 'accent', 'secondary', 'neutral'] as const).map((colorKey) => (
                <div key={colorKey} className="space-y-1.5">
                  <label className="block text-xs font-semibold text-neutral-700 capitalize">
                    {colorKey} Color
                  </label>
                  <div className="flex items-center gap-3">
                    <input
                      type="color"
                      value={colors[colorKey]}
                      onChange={(e) => setColors({ ...colors, [colorKey]: e.target.value })}
                      className="w-10 h-10 rounded-xl border border-neutral-300 cursor-pointer p-0.5 bg-white"
                    />
                    <input
                      type="text"
                      value={colors[colorKey]}
                      onChange={(e) => setColors({ ...colors, [colorKey]: e.target.value })}
                      placeholder="#000000"
                      className="w-full px-3 py-2 text-xs font-mono rounded-xl border border-neutral-300 uppercase"
                    />
                  </div>
                </div>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* ── TAB 3: Contact Info ── */}
      {activeTab === 'contact' && (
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

      {/* ── TAB 4: Business Settings (Shipping & Tax) ── */}
      {activeTab === 'business' && (
        <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 space-y-6">
          <h2 className="text-lg font-bold text-neutral-900 border-b pb-3">Shipping & Tax Calculations</h2>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
            <div>
              <Input
                type="number"
                label="Shipping Flat Rate (₹)"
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
                label="Free Shipping Order Threshold (₹)"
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
                label="Default GST Rate (fraction, e.g. 0.18 for 18%)"
                value={businessSettings.tax_rate}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, tax_rate: parseFloat(e.target.value) || 0 })
                }
                min={0}
                max={0.4}
                step={0.01}
              />
              <p className="text-xs text-neutral-500 mt-1">Used for products without their own GST rate.</p>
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
            </div>
            <div>
              <Input
                label="GST Registration State"
                value={businessSettings.gst_state}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, gst_state: e.target.value })
                }
                placeholder="e.g. Karnataka (defaults to your GSTIN's state)"
              />
              <p className="text-xs text-neutral-500 mt-1">Same-state orders show CGST + SGST; other states show IGST.</p>
              {!legal.gst_exempt && !businessSettings.gst_state?.trim() && !legal.gstin?.trim() && (
                <p className="text-xs text-red-600 mt-1" role="alert">
                  Checkout is blocked until you set your GST registration state or GSTIN (or mark the store GST-exempt).
                </p>
              )}
            </div>
            <div>
              <label className="block text-sm font-medium text-neutral-800 mb-1">GST on Shipping (mixed-rate carts)</label>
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
            <div>
              <Input
                label="Invoice Number Prefix"
                value={businessSettings.invoice_prefix}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, invoice_prefix: e.target.value.replace(/[^A-Za-z0-9]/g, '').slice(0, 4).toUpperCase() })
                }
                placeholder="INV"
              />
              <p className="text-xs text-neutral-500 mt-1">Invoices are numbered like INV/26-27/000001 and restart each April.</p>
            </div>
            <div>
              <Input
                label="Tax Display Label"
                value={businessSettings.tax_name}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, tax_name: e.target.value })
                }
                placeholder="e.g. GST (18%)"
              />
            </div>
            <div>
              <Input
                type="number"
                label="Customer Return Window (Days)"
                value={businessSettings.return_window_days}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, return_window_days: parseInt(e.target.value, 10) || 0 })
                }
                min={0}
                max={90}
                step={1}
              />
            </div>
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
                  onChange={(e) => setLegal({ ...legal, entity_structure: e.target.value as any })}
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
                    placeholder="e.g. 27AAPFU0955K1ZV"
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
                label="Registered Office Address *"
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
                  helperText="Primary email published for consumer rights and statutory legal communications."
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
                  label="Grievance Officer Full Name *"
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
                  label="Grievance Email Address *"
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

      {/* ── Bottom Save Action Bar ── */}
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
          <span>{saving ? 'Saving...' : 'Save Configuration'}</span>
        </Button>
      </div>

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
