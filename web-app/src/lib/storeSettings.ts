// What the store-settings page decides, without any React in it: the tabs, what each form starts as,
// how the saved store becomes the forms, how the forms become the save request, and what is refused
// before a save. useStoreSettings holds the state; the screens are in components/admin/settings.
import type { StorefrontSettingsUpdate } from '../api/storefront';
import { DEFAULT_WORDING, WORDING_LIMITS } from '../contexts/storefrontDefaults';
import type { StorefrontAdminResponse, StorefrontLegal, StoreBranding, TaxRegistration } from '../types/storefront';
import { notificationEmailsError, parseEmailList } from '../utils/emailList';
import { parsePinList, pinListError } from '../utils/pinList';

export type SettingsTab = 'store' | 'legal' | 'shipping' | 'payments' | 'team' | 'activity' | 'status';

export const SETTINGS_TABS: { id: SettingsTab; label: string }[] = [
  { id: 'store', label: 'Store details' },
  { id: 'legal', label: 'Legal & tax' },
  { id: 'shipping', label: 'Shipping & returns' },
  { id: 'payments', label: 'Payments' },
  { id: 'team', label: 'Team' },
  { id: 'activity', label: 'Activity' },
  { id: 'status', label: 'Store status' },
];

/** The tabs with a form to save; the others show their own data. */
export const EDITABLE_TABS: SettingsTab[] = ['store', 'legal', 'shipping', 'payments'];

/** The tab named in the address, or the first one when there is none or it is not a tab. */
export const tabFromParam = (param: string | null): SettingsTab =>
  SETTINGS_TABS.some((tab) => tab.id === param) ? (param as SettingsTab) : 'store';

// The official GST rates (the server accepts only these).
export const GST_RATES: [number, string][] = [
  [0, '0% (nil-rated / exempt goods)'],
  [0.0025, '0.25% (rough diamonds, special rate)'],
  [0.015, '1.5% (cut and polished stones, special rate)'],
  [0.03, '3% (gold, silver, jewellery)'],
  [0.05, '5%'],
  [0.18, '18%'],
  [0.4, '40%'],
];

export const DEFAULT_GRIEVANCE_DESIGNATION = 'Consumer Grievance Redressal Officer';

export interface ContactForm {
  email: string;
  phone: string;
  address: string;
}

export interface BusinessForm {
  shipping_flat_rate: number;
  free_shipping_threshold: number;
  remote_surcharge: number;
  tax_rate: number;
  prices_include_tax: boolean;
  gst_state: string;
  shipping_tax_method: string;
  invoice_prefix: string;
  credit_note_prefix: string;
  return_window_days: number;
  standard_delivery_days: string;
  remote_delivery_days: string;
  cod_enabled: boolean;
  /** Rupees as typed; empty means no limit. */
  cod_max_order_value: string;
  /** Email each customer once, a week after delivery, asking them to review their order. */
  review_requests_enabled: boolean;
}

export const INITIAL_CONTACT: ContactForm = { email: '', phone: '', address: '' };

export const INITIAL_LEGAL: StorefrontLegal = {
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
    designation: DEFAULT_GRIEVANCE_DESIGNATION,
    email: '',
    phone: '',
    address: '',
  },
};

export const INITIAL_BUSINESS: BusinessForm = {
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
  cod_max_order_value: '',
  review_requests_enabled: true,
};

export const NO_BRANDING: StoreBranding = { logo: null, favicon: null };

/** The return reasons as typed, one to a line. */
const reasonList = (text: string) => text.split('\n').map((line) => line.trim()).filter(Boolean);

/** The saved store, as the forms hold it. A section the server did not send leaves its form as it starts. */
export interface LoadedSettings {
  organization: StorefrontAdminResponse['organization'];
  taxRegistration: TaxRegistration | null;
  storeName: string;
  tagline: string;
  description: string;
  branding: StoreBranding;
  contact: ContactForm;
  legal: StorefrontLegal;
  business: BusinessForm;
  /** The return reasons shoppers choose from, one to a line. */
  returnReasons: string;
  reviewPrompt: string;
  chatPlaceholder: string;
  /** The staff emails, as the one comma-separated field. */
  notificationEmails: string;
  /** The PIN codes we don't deliver to, as the one comma-separated field. */
  blockedPins: string;
}

export function settingsFromAdminConfig(adminConfig: StorefrontAdminResponse): LoadedSettings {
  let contact = INITIAL_CONTACT;
  let legal = INITIAL_LEGAL;
  let business = INITIAL_BUSINESS;
  let notificationEmails = '';
  let blockedPins = '';

  if (adminConfig.storefront_config?.contact) {
    contact = {
      email: adminConfig.storefront_config.contact.email || '',
      phone: adminConfig.storefront_config.contact.phone || '',
      address: adminConfig.storefront_config.contact.address || '',
    };
  }
  if (adminConfig.storefront_config?.legal) {
    const leg = adminConfig.storefront_config.legal;
    legal = {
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
        designation: leg.grievance_officer?.designation || DEFAULT_GRIEVANCE_DESIGNATION,
        email: leg.grievance_officer?.email || '',
        phone: leg.grievance_officer?.phone || '',
        address: leg.grievance_officer?.address || '',
      },
    };
  }
  if (adminConfig.business_settings) {
    business = {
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
      // The server may send these as the text "true" or "false".
      cod_enabled: [true, 'true'].includes(adminConfig.business_settings.cod_enabled as boolean | string),
      cod_max_order_value: adminConfig.business_settings.cod_max_order_value
        ? String(adminConfig.business_settings.cod_max_order_value)
        : '',
      review_requests_enabled: ![false, 'false'].includes(adminConfig.business_settings.review_requests_enabled as boolean | string),
    };
    notificationEmails = (adminConfig.business_settings.order_notification_emails || []).join(', ');
    blockedPins = (adminConfig.business_settings.unserviceable_pincodes || []).join(', ');
  }

  const wording = adminConfig.storefront_config?.wording ?? DEFAULT_WORDING;

  return {
    organization: adminConfig.organization,
    taxRegistration: adminConfig.tax_registration || null,
    storeName: adminConfig.storefront_config?.store_name || adminConfig.organization.name || '',
    tagline: adminConfig.storefront_config?.tagline || '',
    description: adminConfig.storefront_config?.description || '',
    branding: adminConfig.branding ?? NO_BRANDING,
    contact,
    legal,
    business,
    returnReasons: wording.return_reasons.join('\n'),
    reviewPrompt: wording.review_prompt,
    chatPlaceholder: wording.chat_placeholder,
    notificationEmails,
    blockedPins,
  };
}

/** What the forms hold, to save. */
export interface SettingsForm {
  storeName: string;
  tagline: string;
  description: string;
  contact: ContactForm;
  legal: StorefrontLegal;
  business: BusinessForm;
  returnReasons: string;
  reviewPrompt: string;
  chatPlaceholder: string;
  notificationEmails: string;
  blockedPins: string;
}

/** What is wrong with the forms that stops a save, and which tab shows it. */
export interface SettingsProblem {
  tab: SettingsTab;
  message: string;
  toastId: string;
}

function returnReasonsError(text: string): string | null {
  const reasons = reasonList(text);
  if (reasons.length === 0 || reasons.length > WORDING_LIMITS.returnReasons) return `give 1 to ${WORDING_LIMITS.returnReasons}, one per line.`;
  if (reasons.some((reason) => reason.length > WORDING_LIMITS.returnReason)) return `keep each to ${WORDING_LIMITS.returnReason} characters or fewer.`;
  return new Set(reasons.map((reason) => reason.toLowerCase())).size === reasons.length ? null : 'list each one once.';
}

export function settingsProblem(form: Pick<SettingsForm, 'notificationEmails' | 'blockedPins' | 'returnReasons'>): SettingsProblem | null {
  const emailsError = notificationEmailsError(form.notificationEmails);
  if (emailsError) {
    return { tab: 'store', message: `Order notification emails: ${emailsError}`, toastId: 'settings-notification-emails' };
  }
  const reasonsError = returnReasonsError(form.returnReasons);
  if (reasonsError) {
    return { tab: 'store', message: `Return reasons: ${reasonsError}`, toastId: 'settings-return-reasons' };
  }
  const pinsError = pinListError(form.blockedPins);
  if (pinsError) {
    return { tab: 'shipping', message: `PIN codes we can't deliver to: ${pinsError}`, toastId: 'settings-blocked-pins' };
  }
  return null;
}

/** The save request. Empty text is left out so the server keeps its default; the rest is trimmed. */
export function settingsPayload(form: SettingsForm): StorefrontSettingsUpdate {
  const {
    storeName, tagline, description, contact, legal, business, returnReasons, reviewPrompt, chatPlaceholder, notificationEmails, blockedPins,
  } = form;
  return {
    name: storeName.trim(),
    storefront_config: {
      store_name: storeName.trim(),
      tagline: tagline.trim(),
      description: description.trim(),
      wording: {
        return_reasons: reasonList(returnReasons),
        // Null, not left out: the server keeps what was saved for a missing key, and restores its default for null.
        review_prompt: reviewPrompt.trim() || null,
        chat_placeholder: chatPlaceholder.trim() || null,
      },
      // Null, not left out, so that clearing a box clears what was saved.
      contact: {
        email: contact.email.trim() || null,
        phone: contact.phone.trim() || null,
        address: contact.address.trim() || null,
      },
      legal: {
        legal_entity_name: legal.legal_entity_name?.trim() || null,
        entity_structure: legal.entity_structure || 'sole_proprietorship',
        registration_number: legal.registration_number?.trim() || null,
        gstin: legal.gstin?.trim() || null,
        gst_exempt: Boolean(legal.gst_exempt),
        registered_address: legal.registered_address?.trim() || null,
        customer_support_email: legal.customer_support_email?.trim() || null,
        customer_support_phone: legal.customer_support_phone?.trim() || null,
        grievance_officer: {
          name: legal.grievance_officer?.name?.trim() || null,
          designation: legal.grievance_officer?.designation?.trim() || DEFAULT_GRIEVANCE_DESIGNATION,
          email: legal.grievance_officer?.email?.trim() || null,
          phone: legal.grievance_officer?.phone?.trim() || null,
          address: legal.grievance_officer?.address?.trim() || null,
        },
      },
    },
    business_settings: {
      ...business,
      cod_max_order_value: business.cod_max_order_value.trim(),
      order_notification_emails: parseEmailList(notificationEmails),
      unserviceable_pincodes: parsePinList(blockedPins),
      standard_delivery_days: business.standard_delivery_days.trim(),
      remote_delivery_days: business.remote_delivery_days.trim(),
    },
  };
}

const COMPANY_STRUCTURES = ['private_limited_company', 'public_limited_company', 'limited_liability_partnership'];

/**
 * Whether the legal details are complete enough to publish. A detail left empty under Legal & tax
 * can be covered by the store's own name, address or contact.
 */
export function isLegalConfigured(legal: StorefrontLegal, storeName: string, contact: ContactForm): boolean {
  return Boolean(
    (
      (legal.legal_entity_name?.trim() || storeName.trim()) &&
      (legal.registered_address?.trim() || contact.address.trim()) &&
      (legal.customer_support_email?.trim() || contact.email.trim() || legal.customer_support_phone?.trim() || contact.phone.trim()) &&
      legal.grievance_officer?.name?.trim() &&
      (legal.grievance_officer?.email?.trim() || legal.customer_support_email?.trim() || contact.email.trim()) &&
      (
        !COMPANY_STRUCTURES.includes(legal.entity_structure || '') ||
        Boolean(legal.registration_number?.trim())
      )
    )
  );
}
