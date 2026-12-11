import { expect, test } from '@playwright/test';
import { open, signIn } from './checkout';
import { OWNER } from './constants';
import { ageSession, authCookie, claimsOf } from './session';

// Customers' tokens last a day, but a session lasts up to 90 days. A customer who comes back
// after the token ran out should still be signed in. These age the token by hand: it is re-signed
// with the API's test secret and an expiry in the past, then the page is loaded afresh, so the
// browser has only the cookie (nothing is kept in memory across a load).
const personalInformation = (page: import('@playwright/test').Page) =>
  page.getByRole('heading', { name: 'Personal Information' });
const refreshCall = (page: import('@playwright/test').Page) =>
  page.waitForResponse((response) => response.url().endsWith('/api/v1/refresh') && response.request().method() === 'POST');

test('a customer who comes back after the token expired is renewed and stays signed in', async ({ page, context }) => {
  await signIn(page);
  const issued = claimsOf((await authCookie(context)).value);
  await ageSession(context);

  const refreshed = refreshCall(page);
  await open(page, '/profile');

  expect((await refreshed).status()).toBe(200);
  await expect(personalInformation(page)).toBeVisible();
  // The cookie now holds a fresh token for the same session, valid for another day.
  const renewed = claimsOf((await authCookie(context)).value);
  expect(renewed.exp).toBeGreaterThan(Date.now() / 1000);
  expect(renewed.auth_time).toBe(issued.auth_time);
});

test('a customer whose session the API no longer has is signed out when the refresh is refused', async ({ page, context }) => {
  await signIn(page);
  await ageSession(context, { forSession: false });

  const refreshed = refreshCall(page);
  await open(page, '/profile');

  expect((await refreshed).status()).toBe(401);
  await expect(personalInformation(page)).toBeHidden();
  expect(await page.evaluate(() => localStorage.getItem('carty_logged_in'))).toBeNull();
});

// F36: the server being briefly unreachable on one load must not sign the customer out for good.
test('a load on which the API is down does not sign the customer out of the next one', async ({ page }) => {
  await signIn(page);
  await page.route('**/api/v1/me', (route) => route.fulfill({ status: 503, json: { success: false, error: 'Service Unavailable' } }));
  await open(page, '/');
  expect(await page.evaluate(() => localStorage.getItem('carty_logged_in'))).toBe('true');

  await page.unroute('**/api/v1/me');
  await open(page, '/profile');
  await expect(personalInformation(page)).toBeVisible();
});

// F37: the store team's session cookie is shared by every tab, so a new tab is signed in too.
test('an owner who opens the admin in a new tab is still signed in', async ({ page, context }) => {
  await signIn(page, OWNER);
  const secondTab = await context.newPage();
  await open(secondTab, '/admin/orders');
  await expect(secondTab).toHaveURL(/\/admin\/orders/);
  await expect(secondTab.getByRole('heading', { name: 'Orders', exact: true })).toBeVisible();
});
