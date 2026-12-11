import type { CartResponse, CartMergeMergedItem, CartMergePayloadItem, CartMergeRejectedItem } from './cartService';
import {
  consolidateGuestItems,
  lineTotal,
  normalizeCart,
  normalizeMoney,
  normalizeNumber,
  readItems,
  resolveGuestCartKey,
  resolveGuestMigrationKey,
  resolveGuestNoticeKey,
  resolveGuestPendingMigrationKey,
  writeItems,
  type AddGuestCartItemInput,
  type GuestCartItem,
  type MigrationNoticeRecord,
  type PendingMigrationRecord,
} from './guestCartStorage';
import { reconcileItems, subtractMergedItems } from './guestCartMerge';

// A shopper's cart before they sign in, kept in the browser per store: its lines, and the
// bookkeeping for merging it into their account's cart at sign-in. How it is stored is in
// ./guestCartStorage, and the merge arithmetic in ./guestCartMerge.

export {
  consolidateGuestItems,
  resolveGuestCartKey,
  resolveGuestMigrationKey,
  resolveGuestNoticeKey,
  resolveGuestPendingMigrationKey,
};
export type { GuestCartItem, MigrationNoticeRecord, PendingMigrationRecord } from './guestCartStorage';

/** A merge of the guest cart, ready to send: its id and lines, and the pending record it resends, if any. */
export interface PreparedMigration {
  migrationId: string;
  payloadItems: CartMergePayloadItem[];
  isExplicitRetry: boolean;
  pending: PendingMigrationRecord | null;
}

export const guestCart = {
  getCart(storeSlug?: string | null): CartResponse {
    return normalizeCart(readItems(storeSlug));
  },

  addItem(input: AddGuestCartItemInput, storeSlug?: string | null): CartResponse {
    const key = resolveGuestCartKey(storeSlug);
    if (!key) {
      return normalizeCart([]);
    }

    const productId = normalizeNumber(input.productId);
    const productVariantId = normalizeNumber(input.productVariantId);
    const items = readItems(storeSlug);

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

    writeItems(items, storeSlug);
    return normalizeCart(items);
  },

  updateItem(itemId: number, quantity: number, storeSlug?: string | null): CartResponse {
    const key = resolveGuestCartKey(storeSlug);
    if (!key) {
      return normalizeCart([]);
    }

    const items = readItems(storeSlug).map((item, index) => {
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

    writeItems(items, storeSlug);
    return normalizeCart(items);
  },

  removeItem(itemId: number, storeSlug?: string | null): CartResponse {
    const key = resolveGuestCartKey(storeSlug);
    if (!key) {
      return normalizeCart([]);
    }

    const items = readItems(storeSlug).filter((_, index) => index + 1 !== itemId);
    writeItems(items, storeSlug);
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
    storeSlug?: string | null
  ): CartResponse {
    const key = resolveGuestCartKey(storeSlug);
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
      return normalizeCart(readItems(storeSlug));
    }

    const remaining = new Map<number, number>();
    purchased.forEach((p) => {
      if (p.product_variant_id) {
        remaining.set(p.product_variant_id, (remaining.get(p.product_variant_id) || 0) + p.quantity);
      }
    });

    const items = readItems(storeSlug).flatMap((item) => {
      const bought = remaining.get(item.product_variant_id) || 0;
      if (!bought) return [item];
      const left = item.quantity - bought;
      remaining.set(item.product_variant_id, Math.max(0, bought - item.quantity));
      return left > 0 ? [{ ...item, quantity: left, total: lineTotal(item.price, left) }] : [];
    });

    writeItems(items, storeSlug);
    window.localStorage.setItem(doneKey, JSON.stringify([...done, orderNumber].slice(-50)));
    return normalizeCart(items);
  },

  clear(storeSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestCartKey(storeSlug);
    if (key) {
      window.localStorage.removeItem(key);
    }

    const migrationKey = resolveGuestMigrationKey(storeSlug);
    if (migrationKey) {
      window.localStorage.removeItem(migrationKey);
    }

    this.clearPendingMigration(storeSlug);
    this.clearNotice(storeSlug);
  },

  getNotice(storeSlug?: string | null): MigrationNoticeRecord | null {
    if (typeof window === 'undefined') {
      return null;
    }

    const key = resolveGuestNoticeKey(storeSlug);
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

  setNotice(notice: MigrationNoticeRecord, storeSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestNoticeKey(storeSlug);
    if (!key) {
      return;
    }

    window.localStorage.setItem(key, JSON.stringify(notice));
  },

  /**
   * The saved merge notice, keeping only the refused lines still in the guest cart; when none
   * are left the saved notice is cleared and there is none.
   */
  restoreNotice(storeSlug?: string | null): MigrationNoticeRecord | null {
    const guest = this.getCart(storeSlug);
    const savedNotice = this.getNotice(storeSlug);
    if (savedNotice && guest.items.length > 0) {
      const validRejected = savedNotice.rejectedItems.filter((rej) =>
        guest.items.some(
          (it) =>
            Number(it.product_id) === Number(rej.product_id) &&
            Number(it.product_variant_id || 0) === Number(rej.product_variant_id || 0)
        )
      );
      if (validRejected.length > 0) {
        return { mergedCount: savedNotice.mergedCount, rejectedItems: validRejected };
      }
    }
    this.clearNotice(storeSlug);
    return null;
  },

  clearNotice(storeSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestNoticeKey(storeSlug);
    if (key) {
      window.localStorage.removeItem(key);
    }
  },

  getMigrationId(storeSlug?: string | null): string {
    if (typeof window === 'undefined') {
      return `mig_${Date.now()}_${Math.random().toString(36).substring(2, 11)}`;
    }

    const key = resolveGuestMigrationKey(storeSlug);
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

  clearMigrationId(storeSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestMigrationKey(storeSlug);
    if (key) {
      window.localStorage.removeItem(key);
    }

    this.clearPendingMigration(storeSlug);
  },

  getPendingMigration(storeSlug?: string | null): PendingMigrationRecord | null {
    if (typeof window === 'undefined') {
      return null;
    }

    const key = resolveGuestPendingMigrationKey(storeSlug);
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

  hasPendingMigration(storeSlug?: string | null): boolean {
    const pending = this.getPendingMigration(storeSlug);
    return Boolean(pending && pending.migration_id && Array.isArray(pending.items) && pending.items.length > 0);
  },

  /**
   * What to send to merge the guest cart, or null when there is nothing to send. A merge sent
   * before without an answer is resent as it was (same id and lines). Otherwise an explicit
   * retry sends every line under a fresh id, and an automatic merge sends only quantities not
   * tried before (quantity - attempted_quantity); either is saved as pending before it is sent.
   */
  prepareMigration(isExplicitRetry: boolean, storeSlug?: string | null): PreparedMigration | null {
    const guest = this.getCart(storeSlug);
    const pending = this.getPendingMigration(storeSlug);

    if (pending && pending.migration_id && pending.items?.length > 0) {
      // Ambiguous failure recovery: resend exact original migration ID and payload
      return {
        migrationId: pending.migration_id,
        payloadItems: pending.items,
        isExplicitRetry: pending.is_explicit_retry ?? isExplicitRetry,
        pending,
      };
    }

    if (!guest.items || guest.items.length === 0) {
      return null;
    }

    let migrationId: string;
    let payloadItems: CartMergePayloadItem[];
    if (isExplicitRetry) {
      // Explicit retry: submit all residual quantities under a fresh migration ID
      this.clearMigrationId(storeSlug);
      this.clearPendingMigration(storeSlug);

      migrationId = this.getMigrationId(storeSlug);
      payloadItems = guest.items.map((item) => ({
        product_id: Number(item.product_id),
        product_variant_id: Number(item.product_variant_id || 0),
        quantity: Number(item.quantity),
      }));
    } else {
      // Automatic migration: submit only fresh additions (quantity - attempted_quantity)
      payloadItems = guest.items
        .map((item) => {
          const freshQty = item.quantity - ((item as GuestCartItem).attempted_quantity || 0);
          return {
            product_id: Number(item.product_id),
            product_variant_id: Number(item.product_variant_id || 0),
            quantity: Math.max(0, freshQty),
          };
        })
        .filter((item) => item.quantity > 0);

      if (payloadItems.length === 0) {
        return null;
      }

      migrationId = this.getMigrationId(storeSlug);
    }

    // Persist pending migration record before network dispatch
    this.setPendingMigration(
      {
        migration_id: migrationId,
        items: payloadItems,
        created_at: Date.now(),
        is_explicit_retry: isExplicitRetry,
      },
      storeSlug
    );
    return { migrationId, payloadItems, isExplicitRetry, pending };
  },

  setPendingMigration(record: PendingMigrationRecord, storeSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestPendingMigrationKey(storeSlug);
    if (!key) {
      return;
    }

    window.localStorage.setItem(key, JSON.stringify(record));
  },

  clearPendingMigration(storeSlug?: string | null) {
    if (typeof window === 'undefined') {
      return;
    }

    const key = resolveGuestPendingMigrationKey(storeSlug);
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
    storeSlug?: string | null
  ): CartResponse {
    const key = resolveGuestCartKey(storeSlug);
    if (!key) {
      return normalizeCart([]);
    }

    const pendingRecord = pending || this.getPendingMigration(storeSlug);
    if (!pendingRecord) {
      return this.pruneMergedItems(result.merged_items || [], storeSlug, false);
    }

    const rawItems = readItems(storeSlug);
    if (rawItems.length === 0) {
      this.clearMigrationId(storeSlug);
      this.clearPendingMigration(storeSlug);
      return normalizeCart([]);
    }

    const finalItems = reconcileItems(consolidateGuestItems(rawItems), pendingRecord, result);

    if (finalItems.length === 0) {
      const cartKey = resolveGuestCartKey(storeSlug);
      if (cartKey && typeof window !== 'undefined') {
        window.localStorage.removeItem(cartKey);
      }
      this.clearMigrationId(storeSlug);
      this.clearPendingMigration(storeSlug);
      return normalizeCart([]);
    }

    // Persist reconciled items to storage first.
    // If storage write throws (e.g. quota limit), the pending migration record is NOT lost!
    writeItems(finalItems, storeSlug);

    // Only clear migration ID and pending record after persistence succeeds
    this.clearMigrationId(storeSlug);
    this.clearPendingMigration(storeSlug);

    return normalizeCart(finalItems);
  },

  pruneMergedItems(
    mergedItems: Array<{ product_id: number; product_variant_id?: number; quantity_added: number }>,
    storeSlug?: string | null,
    markAttempted = true
  ): CartResponse {
    const key = resolveGuestCartKey(storeSlug);
    if (!key) {
      return normalizeCart([]);
    }

    const rawItems = readItems(storeSlug);
    if (rawItems.length === 0) {
      this.clearMigrationId(storeSlug);
      this.clearPendingMigration(storeSlug);
      return normalizeCart([]);
    }

    // Consolidate duplicate entries across matching (product_id, product_variant_id)
    const consolidated = consolidateGuestItems(rawItems);

    subtractMergedItems(consolidated, mergedItems);

    if (consolidated.length === 0) {
      this.clear(storeSlug);
      return normalizeCart([]);
    }

    if (markAttempted) {
      for (const item of consolidated) {
        item.attempted_quantity = item.quantity;
      }
    }

    writeItems(consolidated, storeSlug);
    this.clearMigrationId(storeSlug);
    this.clearPendingMigration(storeSlug);

    return normalizeCart(consolidated);
  },
};

