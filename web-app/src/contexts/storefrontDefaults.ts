import type { StorefrontConfig, StorefrontWording } from '../types/storefront';

/** The server's wording defaults (StorefrontConfig::DEFAULTS), and its limits. */
export const DEFAULT_WORDING: StorefrontWording = {
  return_reasons: ['Damaged or defective', 'Wrong item received', 'Not what I expected', 'Not as described', 'Changed my mind', 'Other'],
  review_prompt: 'How is the quality and value?',
  chat_placeholder: 'Ask about products, prices, delivery...',
};

export const WORDING_LIMITS = { returnReasons: 10, returnReason: 60, reviewPrompt: 150, chatPlaceholder: 80 };

/** The storefront settings used until the store's own have loaded. */
export const DEFAULT_STOREFRONT_CONFIG: StorefrontConfig = {
  store_name: 'Carty',
  tagline: '',
  description: '',
  logo_url: '/logo.svg',
  favicon_url: '/favicon.ico',
  theme: 'modern',
  colors: {
    primary: '#7c3aed',
    accent: '#ec4899',
    secondary: '#14b8a6',
    neutral: '#171717',
  },
  typography: {
    font_family: 'Inter',
    heading_font: 'Outfit',
  },
  layout: {
    banner_style: 'standard',
    product_grid_columns: 4,
  },
  wording: DEFAULT_WORDING,
  contact: {
    email: '',
    phone: '',
    address: '',
  },
  social_links: {
    facebook: 'https://facebook.com',
    twitter: 'https://twitter.com',
    instagram: 'https://instagram.com',
    linkedin: 'https://linkedin.com',
  },
  navigation: [
    { label: 'Home', path: '/' },
    { label: 'Products', path: '/products' },
  ],
  footer: {
    about_text: '',
    copyright_text: '© 2026 Carty. All rights reserved.',
    quick_links: [
      { label: 'Home', path: '/' },
      { label: 'Products', path: '/products' },
      { label: 'Shopping Cart', path: '/cart' },
    ],
    customer_service_links: [
      { label: 'Contact Us', path: '/contact' },
      { label: 'Shipping Info', path: '/shipping' },
      { label: 'Returns', path: '/returns' },
    ],
  },
  policies: {
    free_shipping_threshold: '999',
    return_window_days: 14,
  },
};
