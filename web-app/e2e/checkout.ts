import { expect, type Page } from '@playwright/test';
import { CUSTOMER, PRODUCT_NAME, PRODUCT_PATH } from './constants';

export type Shipping = { fullName: string; email: string; phone: string; address: string; pin: string };

export const shipping = (overrides: Partial<Shipping> = {}): Shipping => ({
  fullName: 'Asha Guest',
  email: 'asha.guest@example.com',
  phone: '9876543210',
  address: '12 MG Road',
  pin: '400001', // Mumbai: fills state and city
  ...overrides,
});

// Opens a page and waits until it is live: the server-rendered HTML shows first, and a click or
// a typed value before React takes over is lost (root.tsx marks <html data-hydrated>).
export async function open(page: Page, path: string) {
  await page.goto(path);
  await expect(page.locator('html[data-hydrated]')).toBeAttached();
}

// A page load restores the session from the cookie after hydration; until then the navbar still
// offers "Login" and, say, a heart tap would send the customer to sign in.
export async function openSignedIn(page: Page, path: string) {
  await open(page, path);
  await expect(page.getByRole('link', { name: 'Login' })).toBeHidden();
}

// From the product page straight to checkout with one of the seeded tee. A signed-in customer
// waits for the page to know it, or the click is lost.
export async function buyNow(page: Page, { signedIn = false } = {}) {
  await (signedIn ? openSignedIn : open)(page, PRODUCT_PATH);
  await expect(page.getByRole('heading', { level: 2, name: PRODUCT_NAME })).toBeVisible();
  await page.getByRole('button', { name: 'Buy Now' }).click();
  await expect(page.getByRole('heading', { name: 'Shipping Information' })).toBeVisible();
}

export async function fillShipping(page: Page, info: Shipping) {
  await page.getByLabel('Full Name').fill(info.fullName);
  await page.getByLabel('Email').fill(info.email);
  await page.getByLabel('Phone Number').fill(info.phone);
  await page.getByRole('textbox', { name: 'Address' }).fill(info.address);
  await page.getByLabel('PIN Code').fill(info.pin);
  if (info.pin) await expect(page.getByLabel('City / Locality')).not.toHaveValue('');
}

export async function reviewOrder(page: Page) {
  await page.getByRole('button', { name: 'Review Order' }).click();
  await expect(page.getByRole('heading', { name: 'Review Your Order' })).toBeVisible();
}

// An amount row (label beside its amount), e.g. checkout's "Total" or the receipt's "To pay on delivery".
export const amountRow = (page: Page, label: string) => page.getByText(label, { exact: true }).locator('..');

export async function signIn(page: Page, account: { email: string; password: string } = CUSTOMER) {
  await open(page, '/login');
  await page.getByRole('textbox', { name: 'Email Address or Phone Number' }).fill(account.email);
  await page.getByRole('textbox', { name: 'Password' }).fill(account.password);
  await page.getByRole('button', { name: 'Sign In' }).click();
  await expect(page).not.toHaveURL(/\/login/);
}
