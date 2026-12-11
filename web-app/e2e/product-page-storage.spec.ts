import { expect, test } from '@playwright/test';
import { open } from './checkout';
import { PRODUCT_PATH } from './constants';

// A browser that blocks site storage (a privacy setting) still gets a working product page: the
// delivery check just doesn't remember the PIN.
test('the delivery check works when the browser blocks storage', async ({ page }) => {
  await page.addInitScript(() => {
    const blocked = () => { throw new DOMException('The operation is insecure.', 'SecurityError'); };
    const { getItem, setItem } = Storage.prototype;
    Storage.prototype.getItem = function (key: string) { return key === 'delivery_pin' ? blocked() : getItem.call(this, key); };
    Storage.prototype.setItem = function (key: string, value: string) { return key === 'delivery_pin' ? blocked() : setItem.call(this, key, value); };
  });
  const errors: string[] = [];
  page.on('pageerror', (error) => errors.push(error.message));

  await open(page, PRODUCT_PATH);
  await page.getByPlaceholder('Enter 6-digit PIN code').fill('400001');
  await page.getByPlaceholder('Enter 6-digit PIN code').press('Enter');

  await expect(page.getByText(/Usually delivered|Couldn't check right now|can't deliver/).first()).toBeVisible();
  expect(errors).toEqual([]);
});
