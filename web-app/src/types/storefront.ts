import type { Money } from '../lib/money';
// web-app/src/types/storefront.ts

import type { ResponsiveImageData } from '../utils/images';
import type { Announcement } from '../api/content';

export type StorefrontTheme = 'modern' | 'classic' | 'minimal' | 'vibrant';
export type BannerStyle = 'standard' | 'hero_split' | 'minimal';

export interface StorefrontColors {
  primary: string;
  accent: string;
  secondary: string;
  neutral: string;
}

export interface StorefrontTypography {
  font_family: string;
  heading_font: string;
}

export interface StorefrontLayout {
  banner_style: BannerStyle;
  product_grid_columns: number;
}

/** What shoppers are asked and offered, in the store's own words (Settings › Store details). */
export interface StorefrontWording {
  return_reasons: string[];
  review_prompt: string;
  chat_placeholder: string;
}

export interface StorefrontContact {
  email?: string | null;
  phone?: string | null;
  address?: string | null;
}

export interface StorefrontSocialLinks {
  facebook?: string | null;
  twitter?: string | null;
  instagram?: string | null;
  linkedin?: string | null;
}

export interface StorefrontNavigationItem {
  label: string;
  path: string;
}

export interface StorefrontFooter {
  about_text?: string;
  copyright_text?: string;
  quick_links?: StorefrontNavigationItem[];
  customer_service_links?: StorefrontNavigationItem[];
}

export type EntityStructure =
  | 'sole_proprietorship'
  | 'partnership'
  | 'limited_liability_partnership'
  | 'private_limited_company'
  | 'public_limited_company'
  | 'other';

export interface GrievanceOfficerConfig {
  name?: string | null;
  designation?: string | null;
  email?: string | null;
  phone?: string | null;
  address?: string | null;
}

export interface StorefrontLegal {
  legal_entity_name?: string | null;
  entity_structure?: EntityStructure | null;
  registration_number?: string | null;
  gstin?: string | null;
  gst_exempt?: boolean | null;
  registered_address?: string | null;
  customer_support_email?: string | null;
  customer_support_phone?: string | null;
  grievance_officer?: GrievanceOfficerConfig | null;
}

export interface StorefrontPolicies {
  /** Amounts are rupees as exact decimal strings ("999.0"); read them with lib/money. */
  /** Null when the store doesn't offer free shipping. Read it with lib/policies. */
  free_shipping_threshold: Money | null;
  /** 0 when the store takes no returns. Read it with lib/policies. */
  return_window_days: number;
  shipping_flat_rate?: Money;
  /** Added to the fee for remote areas; 0 for none. */
  remote_surcharge?: Money;
  /** As typed in Settings › Shipping, e.g. "3-5 business days". */
  standard_delivery_days?: string;
  remote_delivery_days?: string;
  /** GST rate as a fraction ("0.18"). */
  tax_rate?: string | number;
  prices_include_tax?: boolean;
  /** The store offers cash on delivery (Settings › Payments). */
  cash_on_delivery?: boolean;
  /** The largest order total sent cash on delivery; absent for no limit. */
  cod_max_order_value?: Money | null;
}

export interface StorefrontConfig {
  ai_enabled?: boolean;
  store_name: string;
  /** The storefront's public address (https://shop.example.com), for canonical links. */
  site_url?: string;
  tagline: string;
  description: string;
  logo_url: string;
  /** The uploaded logo in responsive sizes; absent when none was uploaded. */
  logo?: ResponsiveImageData | null;
  favicon_url: string;
  /** 180px icon for phone home screens, from the uploaded favicon. */
  apple_touch_icon_url?: string | null;
  /** The announcement bar's current message (Admin › Online store), if any. */
  announcement?: Announcement | null;
  theme: StorefrontTheme;
  colors: StorefrontColors;
  typography: StorefrontTypography;
  layout: StorefrontLayout;
  wording: StorefrontWording;
  contact: StorefrontContact;
  legal?: StorefrontLegal;
  legal_disclosures_configured?: boolean;
  missing_legal_disclosures?: string[];
  social_links: StorefrontSocialLinks;
  navigation: StorefrontNavigationItem[];
  footer: StorefrontFooter;
  policies: StorefrontPolicies;
  /** Which of the store's own pages have content; a page without any isn't linked. */
  pages?: { about: boolean; faq: boolean };
}

export interface StorefrontOrganization {
  id: number;
  name: string;
  slug: string;
  status?: 'draft' | 'published';
  is_active?: boolean;
}

export interface StorefrontPublicResponse {
  organization: StorefrontOrganization;
  storefront_config: StorefrontConfig;
}

export type BrandingAsset = 'logo' | 'favicon';

/** The uploaded logo and favicon, as the settings page shows them. */
export interface StoreBranding {
  logo: (ResponsiveImageData & { filename: string }) | null;
  favicon: { url: string; filename: string } | null;
}

export interface StorefrontAdminResponse {
  branding?: StoreBranding;
  organization: StorefrontOrganization;
  storefront_config: StorefrontConfig;
  business_settings: {
    shipping_flat_rate: number;
    free_shipping_threshold: number;
    remote_surcharge: number;
    tax_rate: number;
    prices_include_tax?: boolean;
    gst_state?: string | null;
    shipping_tax_method?: 'highest_rate' | 'proportional';
    invoice_prefix?: string;
    credit_note_prefix?: string;
    return_window_days: number;
    order_notification_emails?: string[];
    /** PIN codes (or the first 3 to 5 digits of an area) the store doesn't deliver to. */
    unserviceable_pincodes?: string[];
    standard_delivery_days?: string;
    remote_delivery_days?: string;
    cod_enabled?: boolean | string;
    /** Email each customer a week after delivery asking for a review; on unless false. */
    review_requests_enabled?: boolean | string;
    /** Largest order total sent cash on delivery; empty for no limit. */
    cod_max_order_value?: Money | null;
  };
  tax_registration?: TaxRegistration;
}

/** Where the store's GST state comes from, and which document prefixes are locked this financial year. */
export interface TaxRegistration {
  status: 'configured' | 'missing' | 'exempt';
  seller_state: string | null;
  gstin_state: string | null;
  source: 'gst_state' | 'gstin' | null;
  fiscal_year: string;
  locked_prefixes: ('invoice_prefix' | 'credit_note_prefix')[];
}

export interface LaunchChecklistItem {
  key: string;
  label: string;
  status: 'ok' | 'warn' | 'fail';
  detail: string;
  action: string | null;
}

export interface LaunchChecklist {
  ready: boolean;
  items: LaunchChecklistItem[];
}

/**
 * Read-only payment gateway status. Razorpay keys are deployment configuration (server
 * environment variables), never entered or shown in the admin panel.
 */
export interface PaymentStatus {
  provider: 'razorpay';
  configured: boolean;
  mode: 'test' | 'live' | null;
  key_id_hint: string | null;
  webhook_secret_configured: boolean;
  webhook_path: string;
  webhook_events: string[];
  last_webhook: { received_at: string; event_type: string; status: string } | null;
  env_vars: string[];
  warnings: { code: string; message: string }[];
}


