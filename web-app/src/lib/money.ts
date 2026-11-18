/**
 * Money on the client.
 *
 * The API sends amounts as decimal strings in rupees ("1899.5"), the way Rails serialises
 * BigDecimal; older data and guest carts saved in the browser may hold plain numbers. Both are
 * read with `toPaise`, all arithmetic is done in integer paise (so 0.1 + 0.2 never reaches a
 * total), and every amount shown to a person goes through `formatMoney`.
 */
export type Money = string | number;

const DECIMAL = /^(-)?(\d*)(?:\.(\d*))?$/;

/**
 * Rupees (decimal string or number) -> integer paise, rounding half-up to the nearest paisa.
 * Missing or unreadable values count as zero.
 */
export function toPaise(value: Money | null | undefined): number {
  if (value === null || value === undefined) return 0;
  // String(1.005) is "1.005", so numbers are read from their shortest decimal form, never
  // multiplied as floats (1.005 * 100 is 100.49999…).
  const text = (typeof value === 'number' ? (Number.isFinite(value) ? String(value) : '') : value).trim();
  const match = DECIMAL.exec(text);
  if (!match || (match[2] === '' && (match[3] ?? '') === '')) {
    const parsed = Number(text);
    return Number.isFinite(parsed) ? Math.round(parsed * 100) : 0;
  }
  const [, minus, whole, fraction = ''] = match;
  const digits = (fraction + '000').slice(0, 3);
  const paise = Number(whole || '0') * 100 + Number(digits.slice(0, 2)) + (Number(digits[2]) >= 5 ? 1 : 0);
  return minus && paise !== 0 ? -paise : paise;
}

/** Integer paise -> rupees as a number, for inputs and APIs that take rupees. */
export function fromPaise(paise: number): number {
  return Math.round(paise) / 100;
}

/** Integer paise -> "1899.50", the exact decimal string the API accepts. */
export function paiseToDecimal(paise: number): string {
  const sign = paise < 0 ? '-' : '';
  const abs = Math.abs(Math.round(paise));
  return `${sign}${Math.floor(abs / 100)}.${String(abs % 100).padStart(2, '0')}`;
}

/** Adds amounts exactly; returns paise. */
export function sumPaise(values: ReadonlyArray<Money | null | undefined>): number {
  return values.reduce<number>((sum, value) => sum + toPaise(value), 0);
}

/** Line total in paise: unit price × quantity. */
export function lineTotalPaise(price: Money | null | undefined, quantity: number): number {
  return toPaise(price) * Math.max(0, Math.trunc(quantity));
}

const formatters = new Map<string, Intl.NumberFormat>();

function formatter(fractionDigits: 0 | 2): Intl.NumberFormat {
  const key = String(fractionDigits);
  let format = formatters.get(key);
  if (!format) {
    format = new Intl.NumberFormat('en-IN', {
      style: 'currency',
      currency: 'INR',
      minimumFractionDigits: fractionDigits,
      maximumFractionDigits: fractionDigits,
    });
    formatters.set(key, format);
  }
  return format;
}

export interface FormatMoneyOptions {
  /**
   * Always show paise ("₹1,899.00"), as on invoices and order breakdowns. By default whole
   * amounts drop them ("₹1,899"), as Indian storefronts show prices.
   */
  showPaise?: boolean;
}

/** "₹1,899" / "₹1,899.50" / "₹12,34,567.00": Indian grouping, rupee sign. */
export function formatMoney(value: Money | null | undefined, options: FormatMoneyOptions = {}): string {
  return formatPaise(toPaise(value), options);
}

export function formatPaise(paise: number, { showPaise = false }: FormatMoneyOptions = {}): string {
  const digits = showPaise || paise % 100 !== 0 ? 2 : 0;
  return formatter(digits).format(paise / 100);
}
