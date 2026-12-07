import { expect, test, type Page } from '@playwright/test';
import { open, signIn } from './checkout';
import { PRODUCT_NAME, PRODUCT_PATH } from './constants';

// The wishlist is saved on the server, so it follows a customer to another browser instead of
// sitting in this one's localStorage.
const heart = (page: Page) => page.getByRole('button', { name: 'Toggle wishlist' }).first();
// A page load restores the session from the cookie after hydration; until then the navbar still
// offers "Login" and a heart tap would send the customer to sign in.
async function openSignedIn(page: Page, path: string) {
  await open(page, path);
  await expect(page.getByRole('link', { name: 'Login' })).toBeHidden();
}
const wishlistCall = (page: Page, method: 'PUT' | 'DELETE') =>
  page.waitForResponse((response) => /\/api\/v1\/wishlist\/\d+$/.test(response.url()) && response.request().method() === method);

test('a saved product follows the customer to another browser, and removing it sticks', async ({ page, browser, baseURL }) => {
  await signIn(page);
  await openSignedIn(page, PRODUCT_PATH);
  await expect(page.getByRole('heading', { level: 2, name: PRODUCT_NAME })).toBeVisible();

  const saved = wishlistCall(page, 'PUT');
  await heart(page).click();
  expect((await saved).status()).toBe(200);

  // A second browser with no history, signed in as the same customer.
  const elsewhere = await browser.newContext({ baseURL });
  const other = await elsewhere.newPage();
  await signIn(other);
  await openSignedIn(other, '/profile?tab=wishlist');
  await expect(other.getByText(PRODUCT_NAME)).toBeVisible();

  // Taking it off the list there leaves it off after a reload.
  const removed = wishlistCall(other, 'DELETE');
  await heart(other).click();
  expect((await removed).status()).toBe(200);
  await expect(other.getByText(PRODUCT_NAME)).toBeHidden();
  await openSignedIn(other, '/profile?tab=wishlist');
  await expect(other.getByText(/your wishlist is empty/i)).toBeVisible();
  await elsewhere.close();
});
