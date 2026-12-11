import type { StorefrontPolicies } from "../types/storefront";
import { toPaise, type Money } from "./money";

/**
 * What the storefront may promise about shipping and returns. A store can turn free shipping or
 * returns off (a threshold or window of 0); then the pages promise neither.
 */

/** The order total from which shipping is free, or null when the store doesn't offer it. */
export const freeShippingThreshold = (policies?: Partial<Pick<StorefrontPolicies, "free_shipping_threshold">> | null): Money | null => {
  const threshold = policies?.free_shipping_threshold;
  return threshold != null && toPaise(threshold) > 0 ? threshold : null;
};

/** The days a delivered order can be returned in, or null when the store takes no returns. */
export const returnWindowDays = (policies?: Partial<Pick<StorefrontPolicies, "return_window_days">> | null): number | null => {
  const days = Number(policies?.return_window_days ?? 0);
  return days > 0 ? days : null;
};
