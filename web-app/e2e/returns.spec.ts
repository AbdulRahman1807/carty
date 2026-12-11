import { expect, test, type Page } from '@playwright/test';
import { openSignedIn } from './checkout';
import { deliverOrder, openOrderAsOwner, orderCard, placeOrder, requestReturn } from './orders';
import { newCustomer } from './customers';

// A delivered order, a customer asking to send it back, and the store answering. The customer and
// the owner use separate browsers.
// The returns section of the order the owner has open.
async function returnsSection(admin: Page) {
  const heading = admin.getByRole('heading', { name: 'Returns (1)' });
  await expect(heading).toBeVisible();
  return heading.locator('..');
}

test('a customer returns a delivered order and the store approves it and refunds it', async ({ page, request, browser, baseURL }) => {
  const orderNumber = await placeOrder(page, await newCustomer(request));
  await deliverOrder(request, orderNumber);
  await requestReturn(page, orderNumber);

  const { admin, context } = await openOrderAsOwner(browser, baseURL, orderNumber);
  const returns = await returnsSection(admin);
  await expect(returns.getByText('The seam came apart.')).toBeVisible();
  await admin.getByRole('button', { name: 'Approve', exact: true }).click();
  await admin.getByRole('button', { name: 'Approve return' }).click();
  await expect(returns.getByText('Return approved')).toBeVisible();

  // The order was paid in cash, so the team says how the customer was paid back.
  await admin.getByRole('button', { name: 'Items received' }).click();
  await admin.getByLabel('Refunded by').selectOption('UPI');
  await admin.getByLabel(/Reference/).fill('UPI-E2E-1');
  await admin.getByRole('button', { name: 'Mark received and record refund' }).click();
  await expect(returns.getByText('Returned and refunded')).toBeVisible();
  await expect(returns.getByText(/Refunded: ₹550/)).toBeVisible();
  await context.close();

  await openSignedIn(page, '/profile?tab=orders');
  const card = orderCard(page, orderNumber);
  await expect(card.getByText('RETURNED')).toBeVisible();
  await card.getByRole('button', { name: 'View structured items' }).click();
  await expect(card.getByText(/Refunded ₹550/)).toBeVisible();
});

test('the store declines a return and the customer is told', async ({ page, request, browser, baseURL }) => {
  const orderNumber = await placeOrder(page, await newCustomer(request));
  await deliverOrder(request, orderNumber);
  await requestReturn(page, orderNumber);

  const { admin, context } = await openOrderAsOwner(browser, baseURL, orderNumber);
  const returns = await returnsSection(admin);
  await admin.getByRole('button', { name: 'Decline', exact: true }).click();
  // A reason is needed: it is emailed to the customer.
  await expect(admin.getByRole('button', { name: 'Decline return' })).toBeDisabled();
  await admin.getByLabel(/Reason/).fill('Worn items can not be returned.');
  await admin.getByRole('button', { name: 'Decline return' }).click();
  await expect(returns.getByText('Return declined')).toBeVisible();
  await context.close();

  await openSignedIn(page, '/profile?tab=orders');
  const card = orderCard(page, orderNumber);
  await card.getByRole('button', { name: 'View structured items' }).click();
  await expect(card.getByText(/The store declined this return/)).toBeVisible();
});
