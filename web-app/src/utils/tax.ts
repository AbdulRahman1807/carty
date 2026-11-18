import { formatMoney, toPaise, type Money } from '../lib/money';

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

/**
 * Text for the muted note under an order total when GST is already inside the prices.
 * Included GST is never shown as a separate line above the total, where it reads like an
 * extra charge that the total forgot to add.
 */
export function includedGstNote(amount: Money | null | undefined): string {
  return `Includes ${formatMoney(amount, { showPaise: true })} GST`;
}

// ---------------------------------------------------------------------------
// GST breakdown for the admin order view. Reads pricing_details.tax_details as written by the
// backend GstCalculator; returns null for orders priced before GST details were recorded.
// ---------------------------------------------------------------------------

export type SupplyType = 'intra_state' | 'inter_state' | 'export' | 'unknown';

export interface GstComponent {
  label: 'CGST' | 'SGST' | 'IGST' | 'GST (not split)';
  amount: Money;
}

export interface GstNotice {
  code: string;
  severity: 'warning' | 'info';
  message: string;
}

export interface GstSummary {
  supplyType: SupplyType;
  supplyTypeLabel: string;
  sellerState: string | null;
  placeOfSupply: string | null;
  inclusive: boolean;
  taxableAmount: Money;
  taxAmount: Money;
  components: GstComponent[];
  notices: GstNotice[];
}

const SUPPLY_TYPE_LABELS: Record<SupplyType, string> = {
  intra_state: 'Intra-state (CGST + SGST)',
  inter_state: 'Inter-state (IGST)',
  export: 'Export (IGST or zero-rated)',
  unknown: 'Unknown: tax not split',
};

// Amounts in the snapshot are decimal strings (older orders: numbers).
const money = (v: unknown): Money => (typeof v === 'string' || typeof v === 'number' ? v : 0);
const positive = (v: unknown): boolean => toPaise(money(v)) > 0;

const str = (v: unknown): string | null => (typeof v === 'string' && v.trim() ? v.trim() : null);

type Json = Record<string, unknown>;

const asObject = (v: unknown): Json | null => (v && typeof v === 'object' && !Array.isArray(v) ? (v as Json) : null);

function parsePricingDetails(raw: unknown): Json | null {
  if (!raw) return null;
  if (typeof raw === 'string') {
    try {
      return asObject(JSON.parse(raw));
    } catch {
      return null;
    }
  }
  return asObject(raw);
}

function noticeFor(code: string, td: Json, placeOfSupply: string | null): GstNotice {
  switch (code) {
    case 'place_of_supply_pin_mismatch': {
      const check = asObject(td.pin_state_check) ?? {};
      const listed = Array.isArray(check.listed_states) ? check.listed_states.join(' / ') : 'another state';
      const pin = str(check.pin) ?? 'the delivery PIN';
      return {
        code,
        severity: 'warning',
        message: `India Post lists PIN ${pin} under ${listed}, but the customer selected ${placeOfSupply ?? 'a different state'}. The invoice uses the customer's selection; confirm the address with the customer if in doubt.`,
      };
    }
    case 'seller_state_unknown':
      return { code, severity: 'warning', message: "The store's GST registration state was not set when this order was priced, so tax was not split into CGST/SGST/IGST." };
    case 'place_of_supply_unknown':
      return { code, severity: 'warning', message: 'The delivery state was not recognised, so tax was not split into CGST/SGST/IGST.' };
    case 'export_check_lut_zero_rating':
      return { code, severity: 'info', message: 'Export order: check whether it should be zero-rated under your LUT.' };
    default:
      return { code, severity: 'info', message: code.replace(/_/g, ' ') };
  }
}

export function gstSummary(order: { pricing_details?: unknown } | null | undefined): GstSummary | null {
  const pd = parsePricingDetails(order?.pricing_details);
  const td = asObject(pd?.tax_details);
  if (!td || td.regime !== 'GST') return null;

  const known: SupplyType[] = ['intra_state', 'inter_state', 'export'];
  const supplyType: SupplyType = known.includes(td.supply_type as SupplyType) ? (td.supply_type as SupplyType) : 'unknown';
  const placeOfSupply = str(td.place_of_supply);
  const c = asObject(td.components) ?? {};

  const components: GstComponent[] = [];
  if (positive(c.unsplit)) {
    components.push({ label: 'GST (not split)', amount: money(c.unsplit) });
  } else {
    if (positive(c.cgst)) components.push({ label: 'CGST', amount: money(c.cgst) });
    if (positive(c.sgst)) components.push({ label: 'SGST', amount: money(c.sgst) });
    if (positive(c.igst)) components.push({ label: 'IGST', amount: money(c.igst) });
  }

  const warnings = Array.isArray(td.warnings) ? td.warnings.filter((w): w is string => typeof w === 'string') : [];

  return {
    supplyType,
    supplyTypeLabel: SUPPLY_TYPE_LABELS[supplyType],
    sellerState: str(td.seller_state),
    placeOfSupply,
    inclusive: td.inclusive === true,
    taxableAmount: money(td.taxable_amount),
    taxAmount: money(td.tax_amount),
    components,
    notices: warnings.map((w) => noticeFor(w, td, placeOfSupply)),
  };
}
