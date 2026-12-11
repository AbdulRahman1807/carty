import { expect, test, type Page } from '@playwright/test';
import { openSignedIn } from './checkout';
import { deliverOrder, openOrderAsOwner, placeOrder, requestReturn } from './orders';
import { newCustomer } from './customers';

// An order paid online is refunded through Razorpay (the stand-in in fake-razorpay.mjs). The
// refund after a cancellation is made by a background job, so the admin list is read again
// until the payment shows as refunded.
const orderRow = (admin: Page, orderNumber: string) => admin.getByRole('row').filter({ hasText: orderNumber });

test('cancelling an order paid online refunds the customer in full', async ({ page, request, browser, baseURL }) => {
  const orderNumber = await placeOrder(page, await newCustomer(request), { pay: 'online' });
  const { admin, context } = await openOrderAsOwner(browser, baseURL, orderNumber);
  await expect(admin.getByText(/Payment: Paid/i)).toBeVisible();

  await admin.getByRole('button', { name: 'Cancel order' }).click();
  await admin.getByRole('button', { name: 'Cancel order' }).last().click();
  await expect(admin.getByText(/Status: Cancelled/i)).toBeVisible();

  await expect(async () => {
    await admin.reload();
    await expect(orderRow(admin, orderNumber).getByText('Refunded', { exact: true })).toBeVisible({ timeout: 2000 });
  }).toPass({ timeout: 30_000 });

  await orderRow(admin, orderNumber).getByTitle('View details').click();
  await expect(admin.getByText('₹550.00', { exact: true }).first()).toBeVisible();
  await expect(admin.getByText('processed', { exact: true })).toBeVisible();
  await context.close();

  await openSignedIn(page, `/order-confirmation/${orderNumber}`);
  await expect(page.getByText('Cancelled', { exact: true }).first()).toBeVisible();
});

test('a returned item on an order paid online is refunded through Razorpay', async ({ page, request, browser, baseURL }) => {
  const orderNumber = await placeOrder(page, await newCustomer(request), { pay: 'online' });
  await deliverOrder(request, orderNumber);
  await requestReturn(page, orderNumber);

  const { admin, context } = await openOrderAsOwner(browser, baseURL, orderNumber);
  const returns = admin.getByRole('heading', { name: 'Returns (1)' }).locator('..');
  await returns.getByRole('button', { name: 'Approve', exact: true }).click();
  await admin.getByRole('button', { name: 'Approve return' }).click();
  await expect(returns.getByText('Return approved')).toBeVisible();

  // A payment made online is paid back to the card: no refund method to record.
  await returns.getByRole('button', { name: 'Items received' }).click();
  await expect(admin.getByLabel('Refunded by')).toBeHidden();
  await admin.getByRole('button', { name: 'Mark received and refund' }).click();
  await expect(returns.getByText('Returned and refunded')).toBeVisible();
  await expect(returns.getByText(/Refunded: ₹550/)).toBeVisible();

  // The refund Razorpay made is on the order, with the payment now refunded.
  await admin.reload();
  await expect(orderRow(admin, orderNumber).getByText('Refunded', { exact: true })).toBeVisible();
  await orderRow(admin, orderNumber).getByTitle('View details').click();
  await expect(admin.getByText('processed', { exact: true })).toBeVisible();
  await context.close();
});
