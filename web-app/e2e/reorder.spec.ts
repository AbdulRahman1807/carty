import { expect, test } from '@playwright/test';
import { openSignedIn } from './checkout';
import { deliverOrder, orderCard, placeOrder } from './orders';
import { newCustomer } from './customers';

// A delivered order can be bought again from the account page: its products go back in the cart.
// From the cart, a line can be moved to the wishlist instead.
test('Buy again puts a delivered order back in the cart, and a cart line moves to the wishlist', async ({ page, request }) => {
  const orderNumber = await placeOrder(page, await newCustomer(request));
  await deliverOrder(request, orderNumber);

  await openSignedIn(page, '/profile?tab=orders');
  await orderCard(page, orderNumber).getByRole('button', { name: 'Buy again' }).click();
  await expect(page).toHaveURL(/\/cart$/);
  await expect(page.getByRole('heading', { name: 'E2E Tee' })).toBeVisible();

  await page.getByRole('button', { name: 'Move to wishlist' }).click();
  await expect(page.getByText('Your cart is empty')).toBeVisible();

  await openSignedIn(page, '/profile?tab=wishlist');
  await expect(page.getByText('E2E Tee')).toBeVisible();
});
