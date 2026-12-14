import { wishlistApi } from '../api/wishlist';

// The wishlist is kept on the server, per customer. This keeps a copy of the saved product ids
// in memory so the hearts can be drawn straight away; it is filled when a customer signs in and
// emptied when they sign out. Taps update the copy first and revert it if the server refuses.
const LEGACY_KEY = 'wishlist';
const WISHLIST_EVENT = 'wishlist-updated';

let saved = new Set<string>();
// Moves on at sign-out and with each load, so an answer to an earlier request is dropped, never
// shown to the next person.
let session = 0;
// Requests go out one at a time, in the order they were tapped.
let queue: Promise<unknown> = Promise.resolve();

const announce = () => window.dispatchEvent(new CustomEvent(WISHLIST_EVENT));

export function getWishlist(): Set<string> {
  return new Set(saved);
}

export function getWishlistCount(): number {
  return saved.size;
}

/** Reads the customer's saved products from the server. */
export async function loadWishlist(): Promise<void> {
  const asked = ++session;
  const { data } = await wishlistApi.list();
  if (asked !== session) return;
  saved = new Set((data ?? []).map((product) => String(product.id)));
  try {
    // The browser-wide list from before wishlists were saved per customer; it isn't theirs.
    localStorage.removeItem(LEGACY_KEY);
  } catch {
    // Storage is unavailable (private browsing): nothing to clean up.
  }
  announce();
}

export function clearWishlist(): void {
  session += 1;
  if (saved.size === 0) return;
  saved = new Set();
  announce();
}

/** Saves or removes a product and says which it now is. Rejects, with the change undone, if the server refuses. */
export async function toggleWishlistItem(id: string): Promise<boolean> {
  const wasSaved = saved.has(id);
  const asked = session;
  const set = (isSaved: boolean) => {
    if (isSaved) saved.add(id);
    else saved.delete(id);
    announce();
  };

  set(!wasSaved);
  const request = queue.then(() => (wasSaved ? wishlistApi.remove(id) : wishlistApi.add(id)));
  queue = request.catch(() => undefined);
  try {
    await request;
  } catch (error) {
    if (asked === session) set(wasSaved);
    throw error;
  }
  return !wasSaved;
}

export function addWishlistListener(listener: () => void) {
  window.addEventListener(WISHLIST_EVENT, listener);
  return () => window.removeEventListener(WISHLIST_EVENT, listener);
}
