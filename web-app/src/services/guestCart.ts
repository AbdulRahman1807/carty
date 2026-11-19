import type {
  CartItem,
  CartResponse,
  CartMergePayloadItem,
  CartMergeMergedItem,
  CartMergeRejectedItem,
} from './cartService';
import { getStoreSlugFromLocation } from '../utils/storeResolution';
import { lineTotalPaise, paiseToDecimal, toPaise, type Money } from '../lib/money';

const GUEST_CART_PREFIX = 'carty-guest-cart:';
const GUEST_MIGRATION_ID_PREFIX = 'carty-migration-id:';
const GUEST_NOTICE_PREFIX = 'carty-migration-notice:';
const GUEST_PENDING_MIGRATION_PREFIX = 'carty-pending-migration:';

export interface GuestCartItem extends CartItem {
  product_variant_id: number;
  attempted_quantity?: number;
}

/** A line as saved by older versions, which marked a tried line with a flag instead of a count. */
type StoredGuestCartItem = GuestCartItem & { attempted?: boolean };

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

interface AddGuestCartItemInput {
  productId: string | number;
  productVariantId?: string | number;
  quantity: number;
  productName?: string;
  variantName?: string;
  price?: Money;
  image?: string;
}

export function resolveGuestCartKey(storeSlug?: string | null): string | null {
  const slug = storeSlug !== undefined ? storeSlug : getStoreSlugFromLocation();
  if (!slug || !slug.trim()) {
    return null;
  }
  return `${GUEST_CART_PREFIX}${slug.trim().toLowerCase()}`;
}

export function resolveGuestMigrationKey(storeSlug?: string | null): string | null {
  const slug = storeSlug !== undefined ? storeSlug : getStoreSlugFromLocation();
  if (!slug || !slug.trim()) {
    return null;
  }
  return `${GUEST_MIGRATION_ID_PREFIX}${slug.trim().toLowerCase()}`;
}

export function resolveGuestNoticeKey(storeSlug?: string | null): string | null {
  const slug = storeSlug !== undefined ? storeSlug : getStoreSlugFromLocation();
  if (!slug || !slug.trim()) {
    return null;
  }
  return `${GUEST_NOTICE_PREFIX}${slug.trim().toLowerCase()}`;
}

export function resolveGuestPendingMigrationKey(storeSlug?: string | null): string | null {
  const slug = storeSlug !== undefined ? storeSlug : getStoreSlugFromLocation();
  if (!slug || !slug.trim()) {
    return null;
  }
  return `${GUEST_PENDING_MIGRATION_PREFIX}${slug.trim().toLowerCase()}`;
}

function normalizeNumber(value: string | number | undefined, fallback = 0) {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : fallback;
}

// Prices are kept as the API sends them: exact decimal strings in rupees. Carts saved before
// that held numbers, so stored values are normalised on read.
function normalizeMoney(value: Money | null | undefined): string {
  return paiseToDecimal(toPaise(value));
}

function lineTotal(price: Money, quantity: number): string {
  return paiseToDecimal(lineTotalPaise(price, quantity));
}

function normalizeCart(items: GuestCartItem[]): CartResponse {
  return {
    id: 0,
    items: items.map((item, index) => ({
      ...item,
      id: index + 1,
      total: lineTotal(item.price, item.quantity),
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
      existingItem.total = lineTotal(existingItem.price, existingItem.quantity);
      // Invariant: preserve existing attempted_quantity, do not reset!
      existingItem.attempted_quantity = Math.max(
        0,
        Math.min(existingItem.quantity, existingItem.attempted_quantity || 0)
      );
    } else {
      items.push({
        id: items.length + 1,
        product_id: productId,
        product_variant_id: productVariantId,
        product_name: input.productName ?? 'Product',
        variant_name: input.variantName,
        quantity: Math.max(1, input.quantity),
        price: normalizeMoney(input.price),
        total: lineTotal(input.price ?? 0, Math.max(1, input.quantity)),
        image: input.image,
        attempted_quantity: 0,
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

      const newQty = Math.max(1, quantity);
      return {
        ...item,
        quantity: newQty,
        total: lineTotal(item.price, newQty),
        attempted_quantity: Math.max(0, Math.min(newQty, item.attempted_quantity || 0)),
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

  /**
   * Removes what a paid order bought (each variant's ordered quantity) and nothing else, so
   * items added after checkout started stay in the cart. Runs at most once per order number:
   * re-opening an old receipt must not remove items the customer has added again since.
   */
  removePurchased(
    orderNumber: string,
    purchased: { product_variant_id?: number | null; quantity: number }[],
    tenantSlug?: string | null
  ): CartResponse {
    const key = resolveGuestCartKey(tenantSlug);
    if (!key || typeof window === 'undefined') {
      return normalizeCart([]);
    }

    const doneKey = `${key}:purchased_orders`;
    let done: string[] = [];
    try {
      done = JSON.parse(window.localStorage.getItem(doneKey) || '[]');
    } catch {
      done = [];
    }
    if (done.includes(orderNumber)) {
      return normalizeCart(readItems(tenantSlug));
    }

    const remaining = new Map<number, number>();
    purchased.forEach((p) => {
      if (p.product_variant_id) {
        remaining.set(p.product_variant_id, (remaining.get(p.product_variant_id) || 0) + p.quantity);
      }
    });

    const items = readItems(tenantSlug).flatMap((item) => {
      const bought = remaining.get(item.product_variant_id) || 0;
      if (!bought) return [item];
      const left = item.quantity - bought;
      remaining.set(item.product_variant_id, Math.max(0, bought - item.quantity));
      return left > 0 ? [{ ...item, quantity: left, total: lineTotal(item.price, left) }] : [];
    });

    writeItems(items, tenantSlug);
    window.localStorage.setItem(doneKey, JSON.stringify([...done, orderNumber].slice(-50)));
    return normalizeCart(items);
  },

  clear(tenantSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestCartKey(tenantSlug);
    if (key) {
      window.localStorage.removeItem(key);
    }

    const migrationKey = resolveGuestMigrationKey(tenantSlug);
    if (migrationKey) {
      window.localStorage.removeItem(migrationKey);
    }

    this.clearPendingMigration(tenantSlug);
    this.clearNotice(tenantSlug);
  },

  getNotice(tenantSlug?: string | null): MigrationNoticeRecord | null {
    if (typeof window === 'undefined') {
      return null;
    }

    const key = resolveGuestNoticeKey(tenantSlug);
    if (!key) {
      return null;
    }

    try {
      const raw = window.localStorage.getItem(key);
      if (!raw) return null;
      const parsed = JSON.parse(raw);
      if (!parsed || !Array.isArray(parsed.rejectedItems)) return null;
      return parsed;
    } catch {
      return null;
    }
  },

  setNotice(notice: MigrationNoticeRecord, tenantSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestNoticeKey(tenantSlug);
    if (!key) {
      return;
    }

    window.localStorage.setItem(key, JSON.stringify(notice));
  },

  clearNotice(tenantSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestNoticeKey(tenantSlug);
    if (key) {
      window.localStorage.removeItem(key);
    }
  },

  getMigrationId(tenantSlug?: string | null): string {
    if (typeof window === 'undefined') {
      return `mig_${Date.now()}_${Math.random().toString(36).substring(2, 11)}`;
    }

    const key = resolveGuestMigrationKey(tenantSlug);
    if (!key) {
      return `mig_${Date.now()}_${Math.random().toString(36).substring(2, 11)}`;
    }

    let id = window.localStorage.getItem(key);
    if (!id || !id.trim()) {
      id = `mig_${Date.now()}_${Math.random().toString(36).substring(2, 11)}`;
      window.localStorage.setItem(key, id);
    }
    return id;
  },

  clearMigrationId(tenantSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestMigrationKey(tenantSlug);
    if (key) {
      window.localStorage.removeItem(key);
    }

    this.clearPendingMigration(tenantSlug);
  },

  getPendingMigration(tenantSlug?: string | null): PendingMigrationRecord | null {
    if (typeof window === 'undefined') {
      return null;
    }

    const key = resolveGuestPendingMigrationKey(tenantSlug);
    if (!key) {
      return null;
    }

    try {
      const raw = window.localStorage.getItem(key);
      if (!raw) return null;
      const parsed = JSON.parse(raw);
      if (!parsed || !parsed.migration_id || !Array.isArray(parsed.items)) {
        return null;
      }
      return {
        migration_id: String(parsed.migration_id),
        items: parsed.items,
        created_at: Number(parsed.created_at) || Date.now(),
        ...(parsed.is_explicit_retry !== undefined ? { is_explicit_retry: Boolean(parsed.is_explicit_retry) } : {}),
      };
    } catch {
      return null;
    }
  },

  hasPendingMigration(tenantSlug?: string | null): boolean {
    const pending = this.getPendingMigration(tenantSlug);
    return Boolean(pending && pending.migration_id && Array.isArray(pending.items) && pending.items.length > 0);
  },

  setPendingMigration(record: PendingMigrationRecord, tenantSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestPendingMigrationKey(tenantSlug);
    if (!key) {
      return;
    }

    window.localStorage.setItem(key, JSON.stringify(record));
  },

  clearPendingMigration(tenantSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestPendingMigrationKey(tenantSlug);
    if (key) {
      window.localStorage.removeItem(key);
    }
  },

  reconcileMigrationResult(
    pending: PendingMigrationRecord | null | undefined,
    result: {
      cart?: CartResponse;
      merged_items?: CartMergeMergedItem[];
      rejected_items?: CartMergeRejectedItem[];
    },
    tenantSlug?: string | null
  ): CartResponse {
    const key = resolveGuestCartKey(tenantSlug);
    if (!key) {
      return normalizeCart([]);
    }

    const pendingRecord = pending || this.getPendingMigration(tenantSlug);
    if (!pendingRecord) {
      return this.pruneMergedItems(result.merged_items || [], tenantSlug, false);
    }

    const rawItems = readItems(tenantSlug);
    if (rawItems.length === 0) {
      this.clearMigrationId(tenantSlug);
      this.clearPendingMigration(tenantSlug);
      return normalizeCart([]);
    }

    const currentItems = consolidateGuestItems(rawItems);

    // Map submitted items from the immutable pending record
    const submittedMap = new Map<string, number>();
    for (const it of pendingRecord.items || []) {
      const pId = normalizeNumber(it.product_id);
      const pvId = normalizeNumber(it.product_variant_id);
      const mapKey = `${pId}:${pvId}`;
      submittedMap.set(mapKey, (submittedMap.get(mapKey) || 0) + normalizeNumber(it.quantity, 0));
    }

    // Map merged items reported by backend
    const mergedMap = new Map<string, number>();
    for (const it of result.merged_items || []) {
      const pId = normalizeNumber(it.product_id);
      const pvId = normalizeNumber(it.product_variant_id);
      const mapKey = `${pId}:${pvId}`;
      mergedMap.set(mapKey, (mergedMap.get(mapKey) || 0) + normalizeNumber(it.quantity_added, 0));
    }

    // Map rejected/unfulfilled items reported by backend
    const rejectedMap = new Map<string, number>();
    for (const it of result.rejected_items || []) {
      const pId = normalizeNumber(it.product_id);
      const pvId = normalizeNumber(it.product_variant_id);
      const mapKey = `${pId}:${pvId}`;
      const unfulfilled = it.unfulfilled_quantity !== undefined
        ? normalizeNumber(it.unfulfilled_quantity, 0)
        : normalizeNumber(it.requested_quantity, 0);
      rejectedMap.set(mapKey, (rejectedMap.get(mapKey) || 0) + unfulfilled);
    }

    const reconciled: GuestCartItem[] = [];

    for (const item of currentItems) {
      const pId = normalizeNumber(item.product_id);
      const pvId = normalizeNumber(item.product_variant_id);
      const mapKey = `${pId}:${pvId}`;

      const qCurrent = Math.max(0, normalizeNumber(item.quantity, 0));
      const aPrior = Math.max(0, normalizeNumber(item.attempted_quantity, 0));

      if (!submittedMap.has(mapKey)) {
        // Fresh item/variant added after migration dispatch: keep intact and auto-migratable
        reconciled.push({
          ...item,
          quantity: qCurrent,
          attempted_quantity: aPrior,
        });
        continue;
      }

      const qSubmitted = submittedMap.get(mapKey) || 0;
      const qMerged = mergedMap.get(mapKey) || 0;

      let qRejected = rejectedMap.get(mapKey);
      if (qRejected === undefined) {
        qRejected = Math.max(0, qSubmitted - qMerged);
      }

      const qNew = Math.max(0, qCurrent - qMerged);

      if (qNew === 0) {
        // Line fully fulfilled and absorbed into server cart
        continue;
      }

      let aNew: number;
      if (pendingRecord.is_explicit_retry) {
        // Explicit retry: customer explicitly requested remainder retry
        aNew = Math.min(qNew, qRejected);
      } else {
        // Automatic migration: add newly rejected portion to existing attempted residual
        aNew = Math.min(qNew, aPrior + qRejected);
      }

      aNew = Math.max(0, Math.min(qNew, Math.floor(aNew)));

      reconciled.push({
        ...item,
        quantity: qNew,
        total: lineTotal(item.price, qNew),
        attempted_quantity: aNew,
      });
    }

    const finalItems = reconciled.map((item, index) => ({
      ...item,
      id: index + 1,
    }));

    if (finalItems.length === 0) {
      const cartKey = resolveGuestCartKey(tenantSlug);
      if (cartKey && typeof window !== 'undefined') {
        window.localStorage.removeItem(cartKey);
      }
      this.clearMigrationId(tenantSlug);
      this.clearPendingMigration(tenantSlug);
      return normalizeCart([]);
    }

    // Persist reconciled items to storage first.
    // If storage write throws (e.g. quota limit), the pending migration record is NOT lost!
    writeItems(finalItems, tenantSlug);

    // Only clear migration ID and pending record after persistence succeeds
    this.clearMigrationId(tenantSlug);
    this.clearPendingMigration(tenantSlug);

    return normalizeCart(finalItems);
  },

  pruneMergedItems(
    mergedItems: Array<{ product_id: number; product_variant_id?: number; quantity_added: number }>,
    tenantSlug?: string | null,
    markAttempted = true
  ): CartResponse {
    const key = resolveGuestCartKey(tenantSlug);
    if (!key) {
      return normalizeCart([]);
    }

    const rawItems = readItems(tenantSlug);
    if (rawItems.length === 0) {
      this.clearMigrationId(tenantSlug);
      this.clearPendingMigration(tenantSlug);
      return normalizeCart([]);
    }

    // Consolidate duplicate entries across matching (product_id, product_variant_id)
    const consolidated = consolidateGuestItems(rawItems);

    for (const merged of mergedItems) {
      const pId = normalizeNumber(merged.product_id);
      const pvId = normalizeNumber(merged.product_variant_id);
      const qtyAdded = normalizeNumber(merged.quantity_added);

      const targetIndex = consolidated.findIndex(
        (it) => it.product_id === pId && it.product_variant_id === pvId
      );

      if (targetIndex !== -1) {
        const item = consolidated[targetIndex];
        if (item.quantity <= qtyAdded) {
          consolidated.splice(targetIndex, 1);
        } else {
          item.quantity -= qtyAdded;
          item.total = lineTotal(item.price, item.quantity);
          if (item.attempted_quantity !== undefined) {
            item.attempted_quantity = Math.max(0, Math.min(item.quantity, item.attempted_quantity - qtyAdded));
          }
        }
      }
    }

    if (consolidated.length === 0) {
      this.clear(tenantSlug);
      return normalizeCart([]);
    }

    if (markAttempted) {
      for (const item of consolidated) {
        item.attempted_quantity = item.quantity;
      }
    }

    writeItems(consolidated, tenantSlug);
    this.clearMigrationId(tenantSlug);
    this.clearPendingMigration(tenantSlug);

    return normalizeCart(consolidated);
  },
};

