import { expect, test, type Page } from '@playwright/test';
import { open } from './checkout';

// The seeded jacket is chosen by colour and size: Black and Navy in M and L, Navy / L sold out.
const group = (page: Page, name: 'Colour' | 'Size') => page.getByRole('group', { name });
const choice = (page: Page, name: 'Colour' | 'Size', value: string) => group(page, name).getByRole('button', { name: value, exact: true });

test('a product chosen by colour and size shows a row for each, and only offers what exists', async ({ page }) => {
  await open(page, '/products/e2e-jacket');

  // It starts on the cheapest size in stock: Black, M.
  await expect(choice(page, 'Colour', 'Black')).toHaveAttribute('aria-pressed', 'true');
  await expect(choice(page, 'Size', 'M')).toHaveAttribute('aria-pressed', 'true');
  await expect(page.getByText('₹1,500', { exact: true }).first()).toBeVisible();

  // Another colour keeps the size, with that colour's price.
  await choice(page, 'Colour', 'Navy').click();
  await expect(choice(page, 'Colour', 'Navy')).toHaveAttribute('aria-pressed', 'true');
  await expect(choice(page, 'Size', 'M')).toHaveAttribute('aria-pressed', 'true');
  await expect(page.getByText('₹1,600', { exact: true }).first()).toBeVisible();

  // Navy / L is sold out: it can still be picked (to ask to be emailed when it is back), but not bought.
  await choice(page, 'Size', 'L').click();
  await expect(choice(page, 'Size', 'L')).toHaveAttribute('aria-pressed', 'true');
  await expect(page.getByRole('button', { name: 'Add to Cart' })).toBeDisabled();
  await choice(page, 'Colour', 'Black').click();
  await expect(choice(page, 'Size', 'L')).toHaveAttribute('aria-pressed', 'true');
  await expect(page.getByRole('button', { name: 'Add to Cart' })).toBeEnabled();

  // Going to Navy from Black / L moves to a size Navy has.
  await choice(page, 'Colour', 'Navy').click();
  await expect(choice(page, 'Size', 'M')).toHaveAttribute('aria-pressed', 'true');

  // The cart line says which one was bought.
  await choice(page, 'Colour', 'Black').click();
  await choice(page, 'Size', 'L').click();
  await page.getByRole('button', { name: 'Add to Cart' }).click();
  await open(page, '/cart');
  await expect(page.getByText('Black / L')).toBeVisible();
});
