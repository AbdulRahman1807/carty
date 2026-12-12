// The store's own wording (Settings › Store details): the neutral defaults the code starts with,
// and the chat box showing what the owner wrote (the review question and return reasons are
// covered in the browser, e2e/returns.spec.ts).
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';

// The components are compiled for the classic JSX runtime here, so React must be in scope.
globalThis.React = React;

const { DEFAULT_STOREFRONT_CONFIG } = await import('../src/contexts/storefrontDefaults.ts');
const { StorefrontContext } = await import('../src/contexts/useStorefront.ts');
const { ChatInput } = await import('../src/components/chat/ChatInput.tsx');

const render = (element, wording) => renderToStaticMarkup(React.createElement(
  StorefrontContext.Provider,
  { value: { config: { ...DEFAULT_STOREFRONT_CONFIG, wording } } },
  element,
));

const WORDING = { return_reasons: ['Arrived late'], review_prompt: 'How did it cut?', chat_placeholder: 'Ask about steels' };
const chat = React.createElement(ChatInput, { onSendMessage: async () => true, isLoading: false, rateLimitCountdown: 0 });

describe('The wording a store starts with', () => {
  it('has no tagline and assumes nothing about what is sold, the same as the server', () => {
    assert.equal(DEFAULT_STOREFRONT_CONFIG.tagline, '');
    assert.deepEqual(DEFAULT_STOREFRONT_CONFIG.wording, {
      return_reasons: ['Damaged or defective', 'Wrong item received', 'Not what I expected', 'Not as described', 'Changed my mind', 'Other'],
      review_prompt: 'How is the quality and value?',
      chat_placeholder: 'Ask about products, prices, delivery...',
    });
  });
});

describe("The owner's wording on the shopper's screens", () => {
  it('is what the chat box asks for', () => {
    assert.match(render(chat, WORDING), /placeholder="Ask about steels"/);
  });
});
