import { expect, test, type Page } from '@playwright/test';
import { openSignedIn, signIn } from './checkout';
import { PRODUCT_NAME, PRODUCT_PATH } from './constants';
import { newCustomer } from './customers';

// The wishlist is saved on the server, so it follows a customer to another browser instead of
// sitting in this one's localStorage.
const heart = (page: Page) => page.getByRole('button', { name: 'Toggle wishlist' }).first();
const wishlistCall = (page: Page, method: 'PUT' | 'DELETE') =>
  page.waitForResponse((response) => /\/api\/v1\/wishlist\/\d+$/.test(response.url()) && response.request().method() === method);

test('a saved product follows the customer to another browser, and removing it sticks', async ({ page, request, browser, baseURL }) => {
  const customer = await newCustomer(request);
  await signIn(page, customer);
  await openSignedIn(page, PRODUCT_PATH);
  await expect(page.getByRole('heading', { level: 2, name: PRODUCT_NAME })).toBeVisible();

  const saved = wishlistCall(page, 'PUT');
  await heart(page).click();
  expect((await saved).status()).toBe(200);

  // A second browser with no history, signed in as the same customer.
  const elsewhere = await browser.newContext({ baseURL });
  const other = await elsewhere.newPage();
  await signIn(other, customer);
  await openSignedIn(other, '/profile?tab=wishlist');
  await expect(other.getByText(PRODUCT_NAME)).toBeVisible();
  // The list shows before the heart knows it is saved; a tap in between would save, not remove.
  await expect(heart(other)).toHaveAttribute('aria-pressed', 'true');

  // Taking it off the list there leaves it off after a reload.
  const removed = wishlistCall(other, 'DELETE');
  await heart(other).click();
  expect((await removed).status()).toBe(200);
  await expect(other.getByText(PRODUCT_NAME)).toBeHidden();
  await openSignedIn(other, '/profile?tab=wishlist');
  await expect(other.getByText(/your wishlist is empty/i)).toBeVisible();
  await elsewhere.close();
});
