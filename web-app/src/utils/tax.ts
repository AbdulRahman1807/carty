/**
 * Label for an order's tax line. Orders priced GST-inclusive carry
 * pricing_details.tax_inclusive (or tax_details.inclusive); their GST is already
 * contained in the item prices and must not read as an extra charge.
 */
type PricingDetails = {
  tax_inclusive?: boolean;
  tax_details?: { inclusive?: boolean } | null;
} | null | undefined;

export function isTaxInclusive(order: { pricing_details?: unknown } | null | undefined): boolean {
  const pd = order?.pricing_details as PricingDetails;
  if (!pd || typeof pd !== 'object') return false;
  return pd.tax_inclusive === true || pd.tax_details?.inclusive === true;
}

export function taxLineLabel(order: { pricing_details?: unknown } | null | undefined): string {
  return isTaxInclusive(order) ? 'GST (included)' : 'GST';
}
