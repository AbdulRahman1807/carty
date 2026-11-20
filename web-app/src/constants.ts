/**
 * Global Constants
 * 
 * This file contains centralized constants used throughout the frontend.
 */

export const SHOP_NAME = 'Carty';
// Contact details always come from the store's own settings (storefront config). These
// fallbacks stay empty so one store never shows another business's address, phone or email.
export const SHOP_ADDRESS = '';
export const SHOP_PHONE = '';
export const SHOP_EMAIL = '';

// Branding related constants
export const BRAND_TAGLINE = 'Modern Fashion and Lifestyle';
export const LOGO_PATH = '/logo.svg';
export const LOGO_ALT = `${SHOP_NAME} Logo`;

/**
 * Admin Products: a product with fewer units than this in stock (across its variants), but
 * some, counts as "low stock" on the summary card and its stock badge.
 */
export const LOW_STOCK_THRESHOLD = 20;

// Storage keys
export const STORAGE_KEYS = {
    AUTH_TOKEN: 'shophub_auth_token',
    USER_DATA: 'shophub_current_user',
    CART_DATA: 'shophub_cart_data',
    WISH_LIST: 'shophub_wishlist_data',
} as const;

// Combined export for convenience
export const APP_CONSTANTS = {
    shop: {
        name: SHOP_NAME,
        address: SHOP_ADDRESS,
        phone: SHOP_PHONE,
        email: SHOP_EMAIL,
    },
    brand: {
        tagline: BRAND_TAGLINE,
        logo: LOGO_PATH,
        alt: LOGO_ALT,
    },
    storage: STORAGE_KEYS,
} as const;
