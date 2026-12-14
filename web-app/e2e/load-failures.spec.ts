import { expect, test } from '@playwright/test';
import { buyNow, open, signIn } from './checkout';
import { HOME, mockSavedAddresses } from './checkoutMocks';
import { newCustomer } from './customers';
import { releaseRoutes } from './routes';

// A load that fails says so and can be tried again, instead of looking like it is still on its way
// or like there is nothing there.

test.afterEach(releaseRoutes);

test('a guest cart that cannot be priced says so, and is priced on trying again', async ({ page }) => {
  let broken = true;
  await page.route('**/api/v1/cart/summary', (route) =>
    broken ? route.fulfill({ status: 500, json: { success: false } }) : route.fallback());

  await buyNow(page);
  await open(page, '/cart');
  const alert = page.getByRole('alert').filter({ hasText: 'Your cart’s total couldn’t be loaded.' });
  await expect(alert).toBeVisible();

  broken = false;
  await alert.getByRole('button', { name: 'Try again' }).click();
  await expect(alert).toBeHidden();
});

test('saved addresses that cannot be loaded are reported at checkout, with the form to carry on', async ({ page, request }) => {
  const customer = await newCustomer(request);
  await signIn(page, customer);
  await mockSavedAddresses(page, [HOME]);
  let broken = true;
  await page.route('**/api/v1/addresses?*', (route) =>
    broken ? route.fulfill({ status: 500, json: { success: false } }) : route.fallback());

  await buyNow(page, { signedIn: true });
  const alert = page.getByRole('alert').filter({ hasText: 'saved addresses couldn’t be loaded' });
  await expect(alert).toBeVisible();
  await expect(page.getByLabel('Full Name')).toHaveValue(customer.name);

  broken = false;
  await alert.getByRole('button', { name: 'try again' }).click();
  await expect(page.getByText('Asha Home')).toBeVisible();
  await expect(alert).toBeHidden();
});
