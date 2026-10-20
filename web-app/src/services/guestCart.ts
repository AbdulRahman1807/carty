import type { CartItem, CartResponse } from './cartService';
import { getStoreSlugFromLocation } from '../utils/storeResolution';

const GUEST_CART_PREFIX = 'carty-guest-cart:';

export interface GuestCartItem extends CartItem {
  product_variant_id: number;
}

interface AddGuestCartItemInput {
  productId: string | number;
  productVariantId?: string | number;
  quantity: number;
  productName?: string;
  variantName?: string;
  price?: number;
  image?: string;
}

export function resolveGuestCartKey(storeSlug?: string | null): string | null {
  const slug = storeSlug !== undefined ? storeSlug : getStoreSlugFromLocation();
  if (!slug || !slug.trim()) {
    return null;
  }
  return `${GUEST_CART_PREFIX}${slug.trim().toLowerCase()}`;
}

function normalizeNumber(value: string | number | undefined, fallback = 0) {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : fallback;
}

function normalizeCart(items: GuestCartItem[]): CartResponse {
  return {
    id: 0,
    items: items.map((item, index) => ({
      ...item,
      id: index + 1,
      total: Number((item.price * item.quantity).toFixed(2)),
    })),
  };
}

function readItems(tenantSlug?: string | null): GuestCartItem[] {
  if (typeof window === 'undefined') {
    return [];
  }

  const key = resolveGuestCartKey(tenantSlug);
  if (!key) {
    // Missing tenant: fail closed, do not associate with old unscoped or arbitrary storage
    return [];
  }

  try {
    const raw = window.localStorage.getItem(key);
    if (!raw) {
      return [];
    }

    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) {
      return [];
    }

    return parsed.map((item) => ({
      id: normalizeNumber(item.id),
      product_id: normalizeNumber(item.product_id),
      product_variant_id: normalizeNumber(item.product_variant_id),
      product_name: item.product_name ?? 'Product',
      variant_name: item.variant_name ?? '',
      quantity: Math.max(1, normalizeNumber(item.quantity, 1)),
      price: normalizeNumber(item.price),
      total: normalizeNumber(item.total),
      image: item.image ?? '',
    }));
  } catch (error) {
    console.error('Failed to parse guest cart', error);
    return [];
  }
}

function writeItems(items: GuestCartItem[], tenantSlug?: string | null) {
  if (typeof window === 'undefined') {
    return;
  }

  const key = resolveGuestCartKey(tenantSlug);
  if (!key) {
    // Missing tenant: do not persist to unscoped or arbitrary storage
    return;
  }

  window.localStorage.setItem(key, JSON.stringify(items));
}

export const guestCart = {
  getCart(tenantSlug?: string | null): CartResponse {
    return normalizeCart(readItems(tenantSlug));
  },

  addItem(input: AddGuestCartItemInput, tenantSlug?: string | null): CartResponse {
    const key = resolveGuestCartKey(tenantSlug);
    if (!key) {
      return normalizeCart([]);
    }

    const productId = normalizeNumber(input.productId);
    const productVariantId = normalizeNumber(input.productVariantId);
    const items = readItems(tenantSlug);

    const existingItem = items.find(
      (item) =>
        item.product_id === productId &&
        item.product_variant_id === productVariantId
    );

    if (existingItem) {
      existingItem.quantity += input.quantity;
      existingItem.total = Number((existingItem.price * existingItem.quantity).toFixed(2));
    } else {
      items.push({
        id: items.length + 1,
        product_id: productId,
        product_variant_id: productVariantId,
        product_name: input.productName ?? 'Product',
        variant_name: input.variantName,
        quantity: Math.max(1, input.quantity),
        price: normalizeNumber(input.price),
        total: Number((normalizeNumber(input.price) * Math.max(1, input.quantity)).toFixed(2)),
        image: input.image,
      });
    }

    writeItems(items, tenantSlug);
    return normalizeCart(items);
  },

  updateItem(itemId: number, quantity: number, tenantSlug?: string | null): CartResponse {
    const key = resolveGuestCartKey(tenantSlug);
    if (!key) {
      return normalizeCart([]);
    }

    const items = readItems(tenantSlug).map((item, index) => {
      if (index + 1 !== itemId) {
        return item;
      }

      return {
        ...item,
        quantity: Math.max(1, quantity),
        total: Number((item.price * Math.max(1, quantity)).toFixed(2)),
      };
    });

    writeItems(items, tenantSlug);
    return normalizeCart(items);
  },

  removeItem(itemId: number, tenantSlug?: string | null): CartResponse {
    const key = resolveGuestCartKey(tenantSlug);
    if (!key) {
      return normalizeCart([]);
    }

    const items = readItems(tenantSlug).filter((_, index) => index + 1 !== itemId);
    writeItems(items, tenantSlug);
    return normalizeCart(items);
  },

  clear(tenantSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestCartKey(tenantSlug);
    if (!key) {
      return;
    }

    window.localStorage.removeItem(key);
  },
};

