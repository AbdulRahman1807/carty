import { expect, test } from '@playwright/test';
import { open, signIn } from './checkout';
import { OWNER } from './constants';

// Typing in a dialog goes on where the caret is. These type one key at a time, as a person does:
// `fill` sets the whole text at once and would not notice a dialog that takes the caret back after
// every key. They only look: nothing is saved, so the seeded reviews stay as they are.

test.describe('typing in a dialog', () => {
  test.beforeEach(async ({ page }) => {
    await signIn(page, OWNER);
    await open(page, '/admin/reviews');
    await page.getByRole('tab', { name: /Published/ }).click();
  });

  test('a reply to a review can be typed in one go', async ({ page }) => {
    const card = page.getByRole('listitem').filter({ hasText: 'Great fit' });
    await card.getByRole('button', { name: /Reply/ }).click();

    const reply = page.getByLabel('Your reply');
    await reply.click();
    await reply.pressSequentially('Thank you, we are glad it fits.');

    await expect(reply).toHaveValue('Thank you, we are glad it fits.');
    await expect(reply).toBeFocused();
  });

  test('a note on a rejection can be typed in one go', async ({ page }) => {
    const card = page.getByRole('listitem').filter({ hasText: 'Great fit' });
    await card.getByRole('button', { name: 'Reject' }).click();

    const note = page.getByLabel('Note for your team (optional)');
    await note.click();
    await note.pressSequentially('Checked with the customer first.');

    await expect(note).toHaveValue('Checked with the customer first.');
    await expect(note).toBeFocused();
  });
});
