import { expect, test, type Page } from '@playwright/test';
import { openSignedIn, signIn } from './checkout';

// The saved-address form in Account fills the state and city from the PIN, as checkout does.
async function openAddressForm(page: Page) {
  await signIn(page);
  await openSignedIn(page, '/profile?tab=addresses');
  await page.getByRole('button', { name: 'Add New Address' }).first().click();
}
const pin = (page: Page) => page.getByPlaceholder('6-digit PIN code');
const state = (page: Page) => page.locator('select').filter({ has: page.getByRole('option', { name: 'Maharashtra' }) });
const city = (page: Page) => page.getByPlaceholder('Enter city or locality');

test('a PIN fills the state and city of an empty form', async ({ page }) => {
  await openAddressForm(page);
  await pin(page).fill('400001'); // Mumbai

  await expect(state(page)).toHaveValue('Maharashtra');
  await expect(city(page)).toHaveValue('Mumbai');
});

test('a state the customer chose is kept', async ({ page }) => {
  await openAddressForm(page);
  await state(page).selectOption('Karnataka');
  await pin(page).fill('400001');

  // Give the lookup time to answer, then check it left the choice alone.
  await page.waitForResponse((response) => response.url().includes('/address_metadata/pin_lookup'));
  await expect(state(page)).toHaveValue('Karnataka');
  await expect(city(page)).toHaveValue('');
});
