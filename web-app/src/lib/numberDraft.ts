// A number field has to let people clear it and type again. Turning every keystroke straight into a
// number (and an empty box into 0 or 1) makes that impossible: the box snaps back under the caret.
// So the field keeps what was typed, passes up only the numbers that make sense, and settles when the
// person leaves it. useNumberDraft is the hook; these two functions are its rules.

export interface NumberRule {
  min?: number;
  max?: number;
  /** Whole numbers only. */
  integer?: boolean;
}

/** The number the typed text means under the rule, or null when it is empty, not a number, or outside the range. */
export function parseNumberDraft(text: string, rule: NumberRule = {}): number | null {
  const trimmed = text.trim();
  if (trimmed === '') return null;
  const value = Number(trimmed);
  if (!Number.isFinite(value)) return null;
  if (rule.integer && !Number.isInteger(value)) return null;
  if (rule.min !== undefined && value < rule.min) return null;
  if (rule.max !== undefined && value > rule.max) return null;
  return value;
}

/**
 * What the field holds once the person leaves it: the typed number moved into range, or the last
 * good value when the text can't be read as a number (empty, or just "-").
 */
export function settleNumberDraft(text: string, lastGood: number, rule: NumberRule = {}): number {
  const trimmed = text.trim();
  const value = trimmed === '' ? NaN : Number(trimmed);
  if (!Number.isFinite(value)) return lastGood;
  let settled = rule.integer ? Math.trunc(value) : value;
  if (rule.min !== undefined) settled = Math.max(rule.min, settled);
  if (rule.max !== undefined) settled = Math.min(rule.max, settled);
  return settled;
}
