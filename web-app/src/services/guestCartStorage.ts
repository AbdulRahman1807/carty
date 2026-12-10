import type {
  CartItem,
  CartResponse,
  CartMergePayloadItem,
  CartMergeRejectedItem,
} from './cartService';
import { lineTotalPaise, paiseToDecimal, toPaise, type Money } from '../lib/money';

// Where a guest cart is kept (localStorage, one key per store) and how saved lines are read back:
// exact decimal prices, and older saved formats brought up to date. services/guestCart uses it.

const GUEST_CART_PREFIX = 'carty-guest-cart:';
const GUEST_MIGRATION_ID_PREFIX = 'carty-migration-id:';
const GUEST_NOTICE_PREFIX = 'carty-migration-notice:';
const GUEST_PENDING_MIGRATION_PREFIX = 'carty-pending-migration:';

export interface GuestCartItem extends CartItem {
  product_variant_id: number;
  attempted_quantity?: number;
}

/** A line as saved by older versions, which marked a tried line with a flag instead of a count. */
export type StoredGuestCartItem = GuestCartItem & { attempted?: boolean };

/** What the cart page tells a shopper after their guest cart was merged into their account. */
export interface MigrationNoticeRecord {
  mergedCount: number;
  rejectedItems: CartMergeRejectedItem[];
}

export interface PendingMigrationRecord {
  migration_id: string;
  items: CartMergePayloadItem[];
  created_at: number;
  is_explicit_retry?: boolean;
}

export interface AddGuestCartItemInput {
  productId: string | number;
  productVariantId?: string | number;
  quantity: number;
  productName?: string;
  variantName?: string;
  price?: Money;
  image?: string;
}

export function resolveGuestCartKey(storeSlug?: string | null): string | null {
  const slug = storeSlug;
  if (!slug || !slug.trim()) {
    return null;
  }
  return `${GUEST_CART_PREFIX}${slug.trim().toLowerCase()}`;
}

export function resolveGuestMigrationKey(storeSlug?: string | null): string | null {
  const slug = storeSlug;
  if (!slug || !slug.trim()) {
    return null;
  }
  return `${GUEST_MIGRATION_ID_PREFIX}${slug.trim().toLowerCase()}`;
}

export function resolveGuestNoticeKey(storeSlug?: string | null): string | null {
  const slug = storeSlug;
  if (!slug || !slug.trim()) {
    return null;
  }
  return `${GUEST_NOTICE_PREFIX}${slug.trim().toLowerCase()}`;
}

export function resolveGuestPendingMigrationKey(storeSlug?: string | null): string | null {
  const slug = storeSlug;
  if (!slug || !slug.trim()) {
    return null;
  }
  return `${GUEST_PENDING_MIGRATION_PREFIX}${slug.trim().toLowerCase()}`;
}

export function normalizeNumber(value: string | number | undefined, fallback = 0) {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : fallback;
}

// Prices are kept as the API sends them: exact decimal strings in rupees. Carts saved before
// that held numbers, so stored values are normalised on read.
export function normalizeMoney(value: Money | null | undefined): string {
  return paiseToDecimal(toPaise(value));
}

export function lineTotal(price: Money, quantity: number): string {
  return paiseToDecimal(lineTotalPaise(price, quantity));
}

export function normalizeCart(items: GuestCartItem[]): CartResponse {
  return {
    id: 0,
    items: items.map((item, index) => ({
      ...item,
      id: index + 1,
      total: lineTotal(item.price, item.quantity),
    })),
  };
}

export function readItems(storeSlug?: string | null): GuestCartItem[] {
  if (typeof window === 'undefined') {
    return [];
  }

  const key = resolveGuestCartKey(storeSlug);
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

    return parsed.map((item) => {
      const quantity = Math.max(1, normalizeNumber(item.quantity, 1));
      let attemptedQty = 0;

      if (item.attempted_quantity !== undefined && item.attempted_quantity !== null) {
        attemptedQty = normalizeNumber(item.attempted_quantity, 0);
      } else if (item.attempted === true) {
        // Legacy attempted: true becomes attempted_quantity = quantity
        attemptedQty = quantity;
      } else if (item.attempted === false) {
        // Legacy attempted: false becomes attempted_quantity = 0
        attemptedQty = 0;
      } else {
        // Missing legacy flag becomes attempted_quantity = 0
        attemptedQty = 0;
      }

      // Maintain invariant: 0 <= attempted_quantity <= quantity
      attemptedQty = Math.max(0, Math.min(quantity, Math.floor(attemptedQty)));

      return {
        id: normalizeNumber(item.id),
        product_id: normalizeNumber(item.product_id),
        product_variant_id: normalizeNumber(item.product_variant_id),
        product_name: item.product_name ?? 'Product',
        variant_name: item.variant_name ?? '',
        quantity,
        price: normalizeMoney(item.price),
        total: normalizeMoney(item.total),
        image: item.image ?? '',
        attempted_quantity: attemptedQty,
      };
    });
  } catch (error) {
    console.error('Failed to parse guest cart', error);
    return [];
  }
}

export function writeItems(items: GuestCartItem[], storeSlug?: string | null) {
  if (typeof window === 'undefined') {
    return;
  }

  const key = resolveGuestCartKey(storeSlug);
  if (!key) {
    // Missing tenant: do not persist to unscoped or arbitrary storage
    return;
  }

  window.localStorage.setItem(key, JSON.stringify(items));
}

export function consolidateGuestItems(items: StoredGuestCartItem[]): GuestCartItem[] {
  const map = new Map<string, GuestCartItem>();

  for (const item of items) {
    const pId = normalizeNumber(item.product_id);
    const pvId = normalizeNumber(item.product_variant_id);
    const key = `${pId}:${pvId}`;
    const qty = Math.max(1, normalizeNumber(item.quantity, 1));
    const price = normalizeMoney(item.price);

    let itemAttempted = 0;
    if (item.attempted_quantity !== undefined && item.attempted_quantity !== null) {
      itemAttempted = normalizeNumber(item.attempted_quantity, 0);
    } else if (item.attempted === true) {
      itemAttempted = qty;
    } else {
      itemAttempted = 0;
    }
    itemAttempted = Math.max(0, Math.min(qty, Math.floor(itemAttempted)));

    const existing = map.get(key);

    if (existing) {
      existing.quantity += qty;
      existing.total = lineTotal(existing.price, existing.quantity);
      // Accumulate attempted quantities across duplicate entries
      existing.attempted_quantity = (existing.attempted_quantity || 0) + itemAttempted;
      existing.attempted_quantity = Math.max(0, Math.min(existing.quantity, existing.attempted_quantity));
    } else {
      // The legacy flag is replaced by attempted_quantity.
      const { attempted: _legacyFlag, ...line } = item;
      map.set(key, {
        ...line,
        product_id: pId,
        product_variant_id: pvId,
        quantity: qty,
        price,
        total: lineTotal(price, qty),
        attempted_quantity: itemAttempted,
      });
    }
  }

  return Array.from(map.values()).map((item, index) => ({
    ...item,
    id: index + 1,
    attempted_quantity: Math.max(0, Math.min(item.quantity, item.attempted_quantity || 0)),
  }));
}
