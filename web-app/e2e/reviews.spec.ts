import { expect, test } from '@playwright/test';
import { open, openSignedIn, signIn } from './checkout';
import { OWNER, PRODUCT_PATH } from './constants';
import { newCustomer } from './customers';
import { releaseRoutes } from './routes';

test.afterEach(releaseRoutes);

// Two other shoppers' published reviews of the tee are seeded: 5 stars "Great fit" and 2 stars
// "Shrank". A customer reads them, reports one, and the store, in another browser, replies.
test('shoppers sort and filter reviews and report one, and the store replies in public', async ({ page, request, browser, baseURL }) => {
  await signIn(page, await newCustomer(request));
  await openSignedIn(page, PRODUCT_PATH);
  const published = page.getByRole('list', { name: 'Published reviews' });
  const titles = published.getByRole('listitem').locator('span.font-semibold');

  await page.getByLabel('Sort reviews').selectOption('lowest');
  await expect(titles.first()).toHaveText('Shrank');
  await page.getByLabel('Sort reviews').selectOption('highest');
  await expect(titles.first()).toHaveText('Great fit');
  await page.getByLabel('4 stars and up').check();
  await expect(published.getByRole('listitem')).toHaveCount(1);
  await expect(published).toContainText('Great fit');
  await page.getByLabel('4 stars and up').uncheck();
  await expect(published.getByRole('listitem')).toHaveCount(2);

  // Reporting asks why, and tells the shopper the team will look.
  await published.getByRole('listitem').filter({ hasText: 'Shrank' }).getByRole('button', { name: 'Report this review' }).click();
  await page.getByRole('radio', { name: 'Spam or a fake review' }).check();
  await page.getByRole('button', { name: 'Send report' }).click();
  await expect(page.getByText('The team will look at this review.', { exact: false }).first()).toBeVisible();

  // The owner finds it under Reported and replies.
  const context = await browser.newContext({ baseURL });
  const admin = await context.newPage();
  await signIn(admin, OWNER);
  await open(admin, '/admin/reviews');
  await admin.getByRole('tab', { name: /Reported/ }).click();
  const card = admin.getByRole('listitem').filter({ hasText: 'Shrank after the first wash.' });
  await expect(card.getByText('Reported by 1 shopper')).toBeVisible();
  await card.getByRole('button', { name: 'Reply' }).click();
  await admin.getByLabel('Your reply').fill('Sorry about that. Wash it cold and it will hold its size.');
  await admin.getByRole('button', { name: 'Save reply' }).click();
  await expect(admin.getByText('Reply saved').first()).toBeVisible();

  // Keeping it published closes the report.
  await admin.getByRole('listitem').filter({ hasText: 'Shrank after the first wash.' }).getByRole('button', { name: 'Keep published' }).click();
  await expect(admin.getByText('No published review has an open report.')).toBeVisible();
  await context.close();

  // Everyone sees the reply under the review, signed with the store's name.
  await open(page, PRODUCT_PATH);
  await expect(page.getByText('Reply from Carty')).toBeVisible();
  await expect(page.getByText('Wash it cold and it will hold its size.')).toBeVisible();
});

// A shopper who changes the sort before the last one has loaded sees the order they picked last,
// even when the earlier answer arrives later.
test('a slow earlier sort does not overwrite the sort picked after it', async ({ page }) => {
  await page.route(/\/reviews\?.*sort=lowest/, async (route) => {
    const response = await route.fetch();
    await new Promise((resolve) => setTimeout(resolve, 1500));
    await route.fulfill({ response });
  });
  await open(page, PRODUCT_PATH);
  const published = page.getByRole('list', { name: 'Published reviews' });
  const titles = published.getByRole('listitem').locator('span.font-semibold');
  await expect(titles).toHaveCount(2);

  const slowLowest = page.waitForResponse(/\/reviews\?.*sort=lowest/);
  await page.getByLabel('Sort reviews').selectOption('lowest');
  await page.getByLabel('Sort reviews').selectOption('highest');
  await expect(titles.first()).toHaveText('Great fit');
  await slowLowest;
  await page.waitForTimeout(300);
  await expect(titles.first()).toHaveText('Great fit');
});
