import { expect, test } from '@playwright/test';
import { CUSTOMER } from './constants';

// Against the real API (no mocks), so the pages are checked against what the server actually says.

test('a reset link that has expired or was already used says so, and offers a new one', async ({ page }) => {
  await page.goto('/reset-password/not-a-valid-token');
  await page.getByRole('textbox', { name: 'New Password', exact: true }).fill('Fresh-Passw0rd!');
  await page.getByRole('textbox', { name: 'Confirm Password', exact: true }).fill('Fresh-Passw0rd!');
  await page.getByRole('button', { name: 'Reset Password' }).click();

  await expect(page.getByRole('alert').filter({ hasText: 'Invalid or expired reset token' })).toBeVisible();
  await page.getByRole('link', { name: 'Request a new link' }).click();
  await expect(page).toHaveURL(/\/forgot-password$/);
});

test('signing up with an address that already has an account offers to sign in instead', async ({ page }) => {
  await page.goto('/register');
  await page.getByRole('textbox', { name: 'Full Name', exact: true }).fill('Someone Else');
  await page.getByRole('textbox', { name: 'Email Address', exact: true }).fill(CUSTOMER.email);
  await page.getByRole('textbox', { name: 'Password', exact: true }).fill('Fresh-Passw0rd!');
  await page.getByRole('textbox', { name: 'Confirm Password', exact: true }).fill('Fresh-Passw0rd!');
  await page.getByRole('checkbox', { name: 'I agree to the Terms of Service and Privacy Policy' }).check();
  await page.getByRole('button', { name: 'Create Account' }).click();

  await expect(page.getByText('Account already exists')).toBeVisible();
  await expect(page.getByRole('link', { name: 'Sign In Instead' })).toHaveAttribute('href', /\/login\?email=/);
});
