import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const { REJECTION_REASONS, REVIEW_RULES } = await import('../src/lib/reviewRules.ts');

describe('Review rules', () => {
  it('the storefront and admin offer exactly the rejection reasons the API accepts', () => {
    const model = fs.readFileSync(path.resolve('../backend-api/app/models/review.rb'), 'utf-8');
    const listed = model.match(/REJECTION_REASONS = %w\[([^\]]+)\]/)[1].split(/\s+/);
    assert.deepEqual(Object.keys(REJECTION_REASONS).sort(), [...listed].sort());
  });

  it('no rejection reason is about a review being negative', () => {
    for (const label of [...Object.values(REJECTION_REASONS), ...REVIEW_RULES]) {
      assert.doesNotMatch(label, /negative review|too negative|bad review|critical/i, label);
    }
    assert.ok(REVIEW_RULES.some((rule) => /never rejected for being negative/.test(rule)));
  });
});
