import { expect, test, type ElementHandle, type Locator, type Page } from '@playwright/test';
import { open, openSignedIn, signIn } from './checkout';
import { FUTURE, mockOrders, order } from './accountMocks';
import { PRODUCT_PATH } from './constants';
import { openOrderAsOwner, orderCard, placeOrder } from './orders';
import { newCustomer } from './customers';
import { releaseRoutes } from './routes';

// Confirmations of things that can't be undone (cancelling an order, recording cash collected)
// are dialogs a screen reader announces and a keyboard can't leave: focus starts on the safe
// choice, Tab stays inside, Escape closes only the dialog on top, focus goes back to what opened
// it, and nothing closes it while its action is running (WAI-ARIA modal dialog pattern).

const focusIsInside = (dialog: Locator) => dialog.evaluate((element) => element.contains(document.activeElement));
// Whether an element is cut off from assistive technology and input (it or something around it is
// inert). Found by handle or CSS, since role queries may leave inert elements out.
const isInert = (target: Locator | ElementHandle) =>
  (target as Locator).evaluate((element: Element) => element.closest('[inert]') !== null);
const inertCount = (page: Page) => page.locator('[inert]').count();

async function cancelQuestion(page: Page) {
  const orders = await mockOrders(page, [order({ id: 7, order_number: 'ORD-E2E-A', status: 'pending', payment_status: 'unpaid', expires_at: FUTURE })]);
  await signIn(page);
  await openSignedIn(page, '/profile?tab=orders');
  const opener = orderCard(page, 'ORD-E2E-A').getByRole('button', { name: 'Cancel Order' });
  const openerHandle = (await opener.elementHandle())!;
  await opener.click();
  return { orders, opener, openerHandle, dialog: page.getByRole('dialog', { name: 'Cancel Order' }) };
}

test.afterEach(releaseRoutes);

test('the cancel confirmation is a dialog that keeps the keyboard inside and gives focus back', async ({ page }) => {
  const { opener, dialog } = await cancelQuestion(page);

  await expect(dialog).toBeVisible();
  await expect(dialog).toHaveAttribute('aria-modal', 'true');
  await expect(dialog.getByRole('button', { name: 'Keep Order' })).toBeFocused();
  await expect(dialog.getByRole('button', { name: 'Close dialog' })).toBeVisible();

  for (const key of ['Tab', 'Tab', 'Tab', 'Tab', 'Shift+Tab', 'Shift+Tab', 'Shift+Tab', 'Shift+Tab', 'Shift+Tab']) {
    await page.keyboard.press(key);
    expect(await focusIsInside(dialog), `focus after ${key}`).toBe(true);
  }

  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
  await expect(opener).toBeFocused();
});

// A screen reader can't swipe onto the page behind an open confirmation; the toasts stay announced.
test('the page behind the confirmation is inert while it is open, and restored after', async ({ page }) => {
  const { opener, openerHandle, dialog } = await cancelQuestion(page);
  await expect(dialog).toBeVisible();

  expect(await isInert(openerHandle)).toBe(true);
  expect(await isInert(page.locator('a[href="/products"]').first())).toBe(true);
  expect(await isInert(dialog)).toBe(false);
  expect(await isInert(page.locator('.Toastify'))).toBe(false);

  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
  expect(await inertCount(page)).toBe(0);
  await expect(opener).toBeFocused();
});

test('while the cancellation runs, the dialog stays open', async ({ page }) => {
  const { dialog } = await cancelQuestion(page);
  let release!: () => void;
  const held = new Promise<void>((resolve) => { release = resolve; });
  await page.route('**/api/v1/orders/*/cancel', async (route) => { await held; await route.fulfill({ json: { success: true } }); });

  await dialog.getByRole('button', { name: 'Cancel Order' }).click();
  await page.keyboard.press('Escape');
  await page.mouse.click(5, 5);
  await expect(dialog).toBeVisible();
  await expect(dialog.getByRole('button', { name: 'Close dialog' })).toBeDisabled();

  release();
  await expect(page.getByText('Order cancelled successfully')).toBeVisible();
});

test('Escape in a confirmation opened from a window closes only the confirmation', async ({ page, request, browser, baseURL }) => {
  const orderNumber = await placeOrder(page, await newCustomer(request));
  const { admin, context } = await openOrderAsOwner(browser, baseURL, orderNumber);

  const details = admin.getByRole('dialog', { name: `Order Details: ${orderNumber}` });
  const opener = (await details.getByRole('button', { name: 'Cancel order' }).elementHandle())!;
  const sidebarLink = admin.locator('a[href="/admin/orders"]').first();
  expect(await isInert(sidebarLink)).toBe(true);
  expect(await isInert(opener)).toBe(false);

  await opener.click();
  const confirmation = admin.getByRole('dialog', { name: `Cancel order ${orderNumber}?` });
  await expect(confirmation).toBeVisible();
  // The window under the confirmation is inert too, and the page under the window still is.
  expect(await isInert(opener)).toBe(true);
  expect(await isInert(confirmation)).toBe(false);
  expect(await isInert(sidebarLink)).toBe(true);
  await admin.keyboard.press('Escape');

  await expect(confirmation).toBeHidden();
  await expect(details).toBeVisible();
  expect(await isInert(opener)).toBe(false);
  expect(await isInert(sidebarLink)).toBe(true);

  await admin.keyboard.press('Escape');
  await expect(details).toBeHidden();
  expect(await inertCount(admin)).toBe(0);
  await context.close();
});

test('the quantity buttons say what they do', async ({ page }) => {
  await open(page, PRODUCT_PATH);
  await expect(page.getByRole('button', { name: 'Increase quantity' })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Decrease quantity' })).toBeVisible();
});
