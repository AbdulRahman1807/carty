// The products a shopper opened lately, newest first, kept in this browser so the product page
// can offer them again. Only ids are stored: the page asks the API for the products themselves,
// so a price or a product taken off sale is never out of date here.
const KEY = 'recently_viewed';
export const RECENTLY_VIEWED_LIMIT = 12;

function read(): string[] {
  try {
    const parsed: unknown = JSON.parse(localStorage.getItem(KEY) ?? '[]');
    if (!Array.isArray(parsed)) return [];
    return parsed
      .filter((id): id is string | number => (typeof id === 'string' || typeof id === 'number') && /^\d+$/.test(String(id)))
      .map(String)
      .slice(0, RECENTLY_VIEWED_LIMIT);
  } catch {
    // Storage is unavailable (private browsing) or holds something else.
    return [];
  }
}

/** The ids viewed lately, newest first. */
export function getRecentlyViewed(): string[] {
  return read();
}

/** Puts a product at the front of the list, once. */
export function recordRecentlyViewed(id: string | number): void {
  const entry = String(id);
  const next = [entry, ...read().filter((other) => other !== entry)].slice(0, RECENTLY_VIEWED_LIMIT);
  try {
    localStorage.setItem(KEY, JSON.stringify(next));
  } catch {
    // Storage is full or unavailable: the list just isn't kept.
  }
}

/** Forgets what was viewed, for when whoever is using the browser changes. */
export function clearRecentlyViewed(): void {
  try {
    localStorage.removeItem(KEY);
  } catch {
    // Nothing kept, nothing to clear.
  }
}
