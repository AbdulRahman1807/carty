import { expect, test, type Browser, type Page } from '@playwright/test';
import { open, openSignedIn, signIn } from './checkout';
import { OWNER } from './constants';
import { deliverOrder, placeOrder } from './orders';

// A delivered order, a customer asking to send it back, and the store answering. The customer and
// the owner use separate browsers.
// The customer's page lists every order they have placed; this is one order's card.
const orderCard = (page: Page, orderNumber: string) =>
  page
    .locator('div')
    .filter({ has: page.getByText(`Order #${orderNumber}`) })
    .filter({ has: page.getByRole('link', { name: 'View order' }) })
    .last();

async function requestReturn(page: Page, orderNumber: string) {
  await openSignedIn(page, '/profile?tab=orders');
  await orderCard(page, orderNumber).getByRole('button', { name: 'Request return' }).click();
  await expect(page.getByText(`Return items from order #${orderNumber}`)).toBeVisible();
  await page.getByRole('checkbox').first().check();
  await page.getByLabel('Reason').selectOption('Damaged or defective');
  await page.getByLabel(/Details/).fill('The seam came apart.');
  await page.getByRole('button', { name: 'Request return' }).last().click();
  await expect(orderCard(page, orderNumber).getByText('RETURN REQUESTED').first()).toBeVisible();
}

async function openOrderAsOwner(browser: Browser, baseURL: string | undefined, orderNumber: string) {
  const context = await browser.newContext({ baseURL });
  const admin = await context.newPage();
  await signIn(admin, OWNER);
  await open(admin, '/admin/orders');
  await admin.getByRole('row').filter({ hasText: orderNumber }).getByTitle('View details').click();
  const heading = admin.getByRole('heading', { name: 'Returns (1)' });
  await expect(heading).toBeVisible();
  return { admin, context, returns: heading.locator('..') };
}

test('a customer returns a delivered order and the store approves it and refunds it', async ({ page, request, browser, baseURL }) => {
  const orderNumber = await placeOrder(page);
  await deliverOrder(request, orderNumber);
  await requestReturn(page, orderNumber);

  const { admin, context, returns } = await openOrderAsOwner(browser, baseURL, orderNumber);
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
  const orderNumber = await placeOrder(page);
  await deliverOrder(request, orderNumber);
  await requestReturn(page, orderNumber);

  const { admin, context, returns } = await openOrderAsOwner(browser, baseURL, orderNumber);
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
