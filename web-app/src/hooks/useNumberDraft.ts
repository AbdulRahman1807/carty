import { useState, type ChangeEvent } from 'react';
import { parseNumberDraft, settleNumberDraft, type NumberRule } from '../lib/numberDraft';

/**
 * The props for a number field that can be cleared and retyped. `value` is the number the page
 * holds; `onCommit` gets each typed text that is a valid number, and the settled number when the
 * person leaves the field (an empty or out-of-range text goes back to the last good value, or the
 * nearest limit). Spread the result onto an <input type="number"> or the Input component.
 */
export function useNumberDraft(value: number, onCommit: (value: number) => void, rule: NumberRule = {}) {
  // null while the person isn't typing: the field then shows the page's own value.
  const [draft, setDraft] = useState<string | null>(null);

  return {
    value: draft ?? String(value),
    onChange: (event: ChangeEvent<HTMLInputElement>) => {
      const text = event.target.value;
      setDraft(text);
      const typed = parseNumberDraft(text, rule);
      if (typed !== null) onCommit(typed);
    },
    onBlur: () => {
      if (draft === null) return;
      const settled = settleNumberDraft(draft, value, rule);
      setDraft(null);
      if (settled !== value) onCommit(settled);
    },
  };
}
