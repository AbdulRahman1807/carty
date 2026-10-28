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
  ExternalLink
} from 'lucide-react';
import Button from '../../components/ui/Button';
import Input from '../../components/ui/Input';
import { storefrontApi } from '../../api/storefront';
import { useAuth } from '../../contexts/AuthContext';
import {
  StorefrontAdminResponse,
  StorefrontTheme,
  PaymentConfigData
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
  const [activeTab, setActiveTab] = useState<'branding' | 'appearance' | 'contact' | 'business'>('branding');

  const [orgData, setOrgData] = useState<StorefrontAdminResponse['organization'] | null>(null);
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

  const [businessSettings, setBusinessSettings] = useState({
    shipping_flat_rate: 50,
    free_shipping_threshold: 999,
    remote_surcharge: 100,
    tax_rate: 0.18,
    tax_name: 'GST (18%)',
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
        if (adminConfig.business_settings) {
          setBusinessSettings({
            shipping_flat_rate: Number(adminConfig.business_settings.shipping_flat_rate ?? 50),
            free_shipping_threshold: Number(adminConfig.business_settings.free_shipping_threshold ?? 999),
            remote_surcharge: Number(adminConfig.business_settings.remote_surcharge ?? 100),
            tax_rate: Number(adminConfig.business_settings.tax_rate ?? 0.18),
            tax_name: adminConfig.business_settings.tax_name || 'GST (18%)',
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
        },
        business_settings: businessSettings,
      };

      const updated = await storefrontApi.updateAdminConfig(payload);
      setOrgData(updated.organization);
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
                label="Tax Rate (Fraction e.g. 0.18 for 18%)"
                value={businessSettings.tax_rate}
                onChange={(e) =>
                  setBusinessSettings({ ...businessSettings, tax_rate: parseFloat(e.target.value) || 0 })
                }
                min={0}
                max={1}
                step={0.01}
              />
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
