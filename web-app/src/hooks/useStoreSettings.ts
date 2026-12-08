import { useEffect, useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { storefrontApi } from '../api/storefront';
import { useStorefront } from '../contexts/useStorefront';
import {
  INITIAL_BUSINESS, INITIAL_CONTACT, INITIAL_LEGAL, NO_BRANDING, isLegalConfigured, settingsFromAdminConfig,
  settingsPayload, settingsProblem, type BusinessForm, type ContactForm, type SettingsTab,
} from '../lib/storeSettings';
import type { StorefrontAdminResponse, StorefrontLegal, StoreBranding, TaxRegistration } from '../types/storefront';
import { apiErrorMessage } from '../utils/apiError';

interface Options {
  /** Whether the signed-in owner has verified their email, which publishing needs. */
  emailVerified: boolean;
  /** Takes the owner to the tab that shows what a refused save or publish is about. */
  showTab: (tab: SettingsTab) => void;
}

/**
 * Everything the settings page holds: the forms (store, legal, business, staff emails, blocked PINs),
 * whether the store is published, and loading, saving, publishing and returning to draft. What the
 * forms start as, how they are read from and written to the server, and what is refused before a
 * save are in lib/storeSettings.
 */
export function useStoreSettings({ emailVerified, showTab }: Options) {
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [publishing, setPublishing] = useState(false);

  const [orgData, setOrgData] = useState<StorefrontAdminResponse['organization'] | null>(null);
  const [taxRegistration, setTaxRegistration] = useState<TaxRegistration | null>(null);

  const [storeName, setStoreName] = useState('');
  const [tagline, setTagline] = useState('');
  const [description, setDescription] = useState('');
  const [branding, setBranding] = useState<StoreBranding>(NO_BRANDING);
  const { refetch: refetchStorefront } = useStorefront();

  // The header logo and browser icon come from the public config, so reload it after a change.
  const changeBranding = (next: StoreBranding) => {
    setBranding(next);
    refetchStorefront();
  };

  const [contact, setContact] = useState<ContactForm>(INITIAL_CONTACT);
  const [legal, setLegal] = useState<StorefrontLegal>(INITIAL_LEGAL);
  const [businessSettings, setBusinessSettings] = useState<BusinessForm>(INITIAL_BUSINESS);

  // Staff who get new-order, payment-review and return emails, edited as one comma-separated field.
  const [notificationEmails, setNotificationEmails] = useState('');
  const [blockedPins, setBlockedPins] = useState('');

  const loadSettings = async () => {
    setLoading(true);
    try {
      const adminConfig = await storefrontApi.getAdminConfig();

      if (adminConfig) {
        const loaded = settingsFromAdminConfig(adminConfig);
        setOrgData(loaded.organization);
        setTaxRegistration(loaded.taxRegistration);
        setStoreName(loaded.storeName);
        setTagline(loaded.tagline);
        setDescription(loaded.description);
        setBranding(loaded.branding);
        setContact(loaded.contact);
        setLegal(loaded.legal);
        setBusinessSettings(loaded.business);
        setNotificationEmails(loaded.notificationEmails);
        setBlockedPins(loaded.blockedPins);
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

  const legalConfigured = isLegalConfigured(legal, storeName, contact);

  const save = async () => {
    const problem = settingsProblem({ notificationEmails, blockedPins });
    if (problem) {
      toast.error(problem.message, { toastId: problem.toastId });
      showTab(problem.tab);
      return;
    }
    setSaving(true);
    try {
      const payload = settingsPayload({ storeName, tagline, description, contact, legal, business: businessSettings, notificationEmails, blockedPins });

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

  const publish = async () => {
    if (!emailVerified) {
      toast.error('Email verification required before publishing your storefront.', { toastId: 'storefront-publish-unverified' });
      return;
    }

    if (!legalConfigured) {
      toast.error('Complete your legal details (Legal & tax tab) before publishing.', { toastId: 'storefront-publish-unconfigured-legal' });
      showTab('legal');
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

  const unpublish = async () => {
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

  return {
    loading, saving, publishing,
    isPublished: orgData?.status === 'published',
    taxRegistration,
    storeName, setStoreName, tagline, setTagline, description, setDescription,
    branding, changeBranding,
    contact, setContact,
    legal, setLegal,
    businessSettings, setBusinessSettings,
    notificationEmails, setNotificationEmails,
    blockedPins, setBlockedPins,
    save, publish, unpublish,
  };
}

export type StoreSettingsState = ReturnType<typeof useStoreSettings>;
