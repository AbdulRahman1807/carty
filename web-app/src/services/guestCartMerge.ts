import type { CartMergeMergedItem, CartMergeRejectedItem } from './cartService';
import { lineTotal, normalizeNumber, type GuestCartItem, type PendingMigrationRecord } from './guestCartStorage';

// The arithmetic of merging a guest cart into the account's cart at sign-in: what stays in the
// guest cart once the server reports what it merged and what it couldn't. No storage here;
// services/guestCart reads and saves the lines around these.

export interface MergeResult {
  merged_items?: CartMergeMergedItem[];
  rejected_items?: CartMergeRejectedItem[];
}

/**
 * The guest cart's lines after a merge: each line the merge was sent loses what the server
 * merged, and remembers how much was tried and refused (attempted_quantity, so it isn't sent
 * again automatically). Lines added after the merge was sent are kept as they are. Numbered from 1.
 */
export function reconcileItems(currentItems: GuestCartItem[], pendingRecord: PendingMigrationRecord, result: MergeResult): GuestCartItem[] {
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

  return reconciled.map((item, index) => ({
    ...item,
    id: index + 1,
  }));
}

/** Takes what the server merged out of the (consolidated) lines, in place; a line merged in full is removed. */
export function subtractMergedItems(
  consolidated: GuestCartItem[],
  mergedItems: Array<{ product_id: number; product_variant_id?: number; quantity_added: number }>
): void {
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
}
