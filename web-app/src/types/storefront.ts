// web-app/src/types/storefront.ts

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
  show_featured_products: boolean;
  show_new_arrivals: boolean;
  show_categories: boolean;
  show_promotions: boolean;
  show_newsletter: boolean;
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

export interface StorefrontPolicies {
  free_shipping_threshold: number;
  return_window_days: number;
  shipping_flat_rate?: number;
  tax_rate?: number;
  tax_name?: string;
}

export interface StorefrontConfig {
  ai_enabled?: boolean;
  store_name: string;
  tagline: string;
  description: string;
  logo_url: string;
  favicon_url: string;
  theme: StorefrontTheme;
  colors: StorefrontColors;
  typography: StorefrontTypography;
  layout: StorefrontLayout;
  contact: StorefrontContact;
  social_links: StorefrontSocialLinks;
  navigation: StorefrontNavigationItem[];
  footer: StorefrontFooter;
  policies: StorefrontPolicies;
}

export interface StorefrontOrganization {
  id: number;
  name: string;
  slug: string;
  status?: 'draft' | 'published' | 'archived';
  is_active?: boolean;
}

export interface StorefrontPublicResponse {
  organization: StorefrontOrganization;
  storefront_config: StorefrontConfig;
}

export interface StorefrontAdminResponse {
  organization: StorefrontOrganization;
  storefront_config: StorefrontConfig;
  business_settings: {
    shipping_flat_rate: number;
    free_shipping_threshold: number;
    remote_surcharge: number;
    tax_rate: number;
    tax_name: string;
    return_window_days: number;
  };
}

export interface PaymentConfigData {
  configured: boolean;
  provider: 'razorpay';
  id?: number;
  org_id?: number;
  key_id?: string;
  masked_key_id?: string;
  environment?: 'production' | 'test' | 'development';
  version?: number;
  is_active?: boolean;
}

export interface SavePaymentConfigPayload {
  key_id: string;
  key_secret: string;
  webhook_secret: string;
  environment?: 'production' | 'test';
}


