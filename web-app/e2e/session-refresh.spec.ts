import { expect, test } from '@playwright/test';
import { open, signIn } from './checkout';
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
