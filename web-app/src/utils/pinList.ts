/** PIN codes the store can't deliver to (backend: Organization::MAX_UNSERVICEABLE_PINCODES). */
export const MAX_UNSERVICEABLE_PINCODES = 500;

const PIN_ENTRY = /^[1-9]\d{2,5}$/;

/** "560001, 7440\n6820" -> ["560001", "7440", "6820"]. Accepts commas, spaces or new lines. */
export function parsePinList(value: string): string[] {
  return [...new Set(value.split(/[\s,;]+/).filter(Boolean))];
}

/** A message for the field, or null when the list is valid. The server validates it too. */
export function pinListError(value: string): string | null {
  const pins = parsePinList(value);
  if (pins.length > MAX_UNSERVICEABLE_PINCODES) return `Use at most ${MAX_UNSERVICEABLE_PINCODES} entries.`;
  const invalid = pins.filter((pin) => !PIN_ENTRY.test(pin));
  return invalid.length ? `Use 3 to 6 digits, not starting with 0: ${invalid.slice(0, 5).join(', ')}` : null;
}
