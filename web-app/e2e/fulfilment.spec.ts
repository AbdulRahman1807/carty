import { expect, test, type Page } from '@playwright/test';
import { openSignedIn } from './checkout';
import { openOrderAsOwner, placeOrder } from './orders';
import { newCustomer } from './customers';

// The store team moves a cash-on-delivery order along in the admin orders list; the customer
// follows it on the order's page. They use separate browsers.
const orderStatus = (page: Page, status: string) => page.getByText(new RegExp(`Status: ${status}`, 'i'));
const customerSees = async (page: Page, orderNumber: string) => {
  await openSignedIn(page, `/order-confirmation/${orderNumber}`);
};

test('the store takes an order to the customer and the customer follows it', async ({ page, request, browser, baseURL }) => {
  const orderNumber = await placeOrder(page, await newCustomer(request));
  const { admin, context } = await openOrderAsOwner(browser, baseURL, orderNumber);
  await expect(orderStatus(admin, 'Confirmed')).toBeVisible();

  await admin.getByRole('button', { name: 'Mark processing' }).click();
  await expect(orderStatus(admin, 'Processing')).toBeVisible();

  // Shipping asks for the courier and the tracking number, and emails both to the customer.
  await admin.getByRole('button', { name: 'Mark shipped' }).click();
  await expect(admin.getByRole('button', { name: 'Mark shipped' }).last()).toBeDisabled();
  await admin.getByLabel('Courier', { exact: true }).selectOption('Other courier');
  await admin.getByLabel('Courier name').fill('E2E Couriers');
  await expect(admin.getByRole('button', { name: 'Mark shipped' }).last()).toBeDisabled();
  await admin.getByLabel('Tracking number').fill('E2E123456');
  await admin.getByRole('button', { name: 'Mark shipped' }).last().click();
  await expect(orderStatus(admin, 'Shipped')).toBeVisible();

  await customerSees(page, orderNumber);
  await expect(page.getByRole('heading', { name: 'Shipment Tracking' })).toBeVisible();
  await expect(page.getByText('E2E Couriers')).toBeVisible();
  await expect(page.getByText('E2E123456')).toBeVisible();

  // Delivery of a cash order records the cash the courier collected.
  await admin.getByRole('button', { name: 'Mark delivered' }).click();
  await admin.getByRole('button', { name: 'Delivered, cash collected' }).click();
  await expect(orderStatus(admin, 'Delivered')).toBeVisible();
  await expect(admin.getByText(/Payment: Paid/i)).toBeVisible();
  await context.close();

  await customerSees(page, orderNumber);
  await expect(page.getByText('Delivered', { exact: true }).first()).toBeVisible();
});

test('the store cancels an order and the customer sees it cancelled', async ({ page, request, browser, baseURL }) => {
  const orderNumber = await placeOrder(page, await newCustomer(request));
  const { admin, context } = await openOrderAsOwner(browser, baseURL, orderNumber);

  await admin.getByRole('button', { name: 'Cancel order' }).click();
  await admin.getByRole('button', { name: 'Cancel order' }).last().click();
  await expect(orderStatus(admin, 'Cancelled')).toBeVisible();
  await expect(admin.getByText('This order is cancelled.')).toBeVisible();
  await context.close();

  await customerSees(page, orderNumber);
  await expect(page.getByText('Cancelled', { exact: true }).first()).toBeVisible();
});

test('a courier brings a cash order back undelivered: it is cancelled, tax-reversed and nothing was paid', async ({ page, request, browser, baseURL }) => {
  const orderNumber = await placeOrder(page, await newCustomer(request));
  const { admin, context } = await openOrderAsOwner(browser, baseURL, orderNumber);

  await admin.getByRole('button', { name: 'Mark processing' }).click();
  await expect(orderStatus(admin, 'Processing')).toBeVisible();
  await admin.getByRole('button', { name: 'Mark shipped' }).click();
  await admin.getByLabel('Courier', { exact: true }).selectOption('Other courier');
  await admin.getByLabel('Courier name').fill('E2E Couriers');
  await admin.getByLabel('Tracking number').fill('E2E654321');
  await admin.getByRole('button', { name: 'Mark shipped' }).last().click();
  await expect(orderStatus(admin, 'Shipped')).toBeVisible();

  // Only a shipped order can come back; the store records why, and the items go back in stock.
  await admin.getByRole('button', { name: 'Returned by courier' }).click();
  await expect(admin.getByText(/there's nothing to refund; its tax invoice is reversed with a credit note/)).toBeVisible();
  await admin.getByLabel("Why it couldn't be delivered").fill('Customer was not reachable');
  await admin.getByRole('button', { name: 'Mark returned' }).click();
  await expect(orderStatus(admin, 'Cancelled')).toBeVisible();
  await expect(admin.getByText('This order is cancelled.')).toBeVisible();
  // It was never paid, so no cash payment is recorded.
  await expect(admin.getByText(/Payment: Paid/i)).toHaveCount(0);
  await context.close();

  await customerSees(page, orderNumber);
  await expect(page.getByText('Cancelled', { exact: true }).first()).toBeVisible();
  await expect(page.getByText(/Credit note /).first()).toBeVisible();
});
