import { expect, test, type Page } from '@playwright/test';
import { openSignedIn, signIn } from './checkout';
import { OWNER } from './constants';

// The navbar's account menu: the initial and first name ("E2E" for both seeded accounts).
const accountMenu = (page: Page) => page.getByRole('button', { name: /^E\s*E2E$/ });

// Loaded data is kept in memory between pages. Signing out must forget it, or the next person to
// sign in in the same tab sees the last one's addresses (or orders) while theirs load.
test("signing out forgets what was loaded, so the next account in the tab never sees the last one's addresses", async ({ page }) => {
  let addressLoads = 0;
  await page.route(
    (url) => url.pathname === '/api/v1/addresses',
    (route) => {
      addressLoads += 1;
      // The customer's address the first time; after that the list can't be read, so the
      // only address that could show is one left in memory.
      if (addressLoads === 1) {
        return route.fulfill({
          json: {
            success: true,
            data: [{ id: 1, full_name: 'Asha Rao', phone_number: '9876543210', address_line_1: '12 MG Road', address_line_2: null,
              city: 'Mumbai', state: 'Maharashtra', postal_code: '400001', country: 'IN', is_default: true, address_type: 'shipping' }],
          },
        });
      }
      return route.fulfill({ status: 500, json: { success: false, error: 'Something went wrong' } });
    },
  );

  await signIn(page);
  await openSignedIn(page, '/profile?tab=addresses');
  await expect(page.getByText('Asha Rao')).toBeVisible();

  // Out and back in as someone else without reloading the page.
  await accountMenu(page).click();
  await page.getByRole('button', { name: 'Sign Out' }).click();
  await page.getByRole('link', { name: 'Login' }).click();
  await page.getByRole('textbox', { name: 'Email Address or Phone Number' }).fill(OWNER.email);
  await page.getByRole('textbox', { name: 'Password' }).fill(OWNER.password);
  await page.getByRole('button', { name: 'Sign In' }).click();
  // An owner lands in the admin; back to the shop (still without a reload) for their account page.
  await page.getByRole('link', { name: 'Back to Store' }).click();
  await accountMenu(page).click();
  await page.getByRole('link', { name: 'My Profile' }).click();
  await page.getByRole('button', { name: 'Addresses', exact: true }).click();

  await expect(page.getByText('No Saved Addresses')).toBeVisible();
  await expect(page.getByText('Asha Rao')).toBeHidden();
});
