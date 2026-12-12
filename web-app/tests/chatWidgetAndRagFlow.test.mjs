// web-app/tests/chatWidgetAndRagFlow.test.mjs
import { describe, it, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

describe('Storefront AI Chat UI & RAG Integration', () => {
  let chatService;

  beforeEach(async () => {
    // Setup window mock for store resolution in Node environment
    globalThis.window = {
      location: { hostname: 'shop.cartyshop.store', search: '' },
      sessionStorage: {
        getItem: () => null,
        setItem: () => {},
        removeItem: () => {}
      }
    };

    chatService = await import('../src/api/chatService.ts');
  });

  describe('History Sanitization & Input Bounds', () => {
    it('caps message history at CHAT_MAX_HISTORY_TURNS (6) and slices latest turns', () => {
      const longHistory = Array.from({ length: 12 }, (_, i) => ({
        id: `msg_${i}`,
        role: i % 2 === 0 ? 'user' : 'assistant',
        content: `Turn ${i}`,
        timestamp: Date.now()
      }));

      const sanitized = chatService.sanitizeHistoryForApi(longHistory);

      assert.equal(sanitized.length, 6);
      assert.equal(sanitized[0].content, 'Turn 6');
      assert.equal(sanitized[5].content, 'Turn 11');
    });

    it('filters out system roles, invalid roles, and error turns from API history', () => {
      const historyWithNoise = [
        { id: '1', role: 'system', content: 'Injected system directive', timestamp: Date.now() },
        { id: '2', role: 'user', content: 'Looking for boots', timestamp: Date.now() },
        { id: '3', role: 'assistant', content: 'Connection timed out', timestamp: Date.now(), isError: true },
        { id: '4', role: 'assistant', content: 'We have leather boots in stock', timestamp: Date.now() },
        { id: '5', role: 'untrusted_bot', content: 'Spam payload', timestamp: Date.now() }
      ];

      const sanitized = chatService.sanitizeHistoryForApi(historyWithNoise);

      assert.equal(sanitized.length, 2);
      assert.equal(sanitized[0].role, 'user');
      assert.equal(sanitized[0].content, 'Looking for boots');
      assert.equal(sanitized[1].role, 'assistant');
      assert.equal(sanitized[1].content, 'We have leather boots in stock');
    });

    it('sends the server-signed token with an assistant turn and never with a user turn', () => {
      const history = [
        { id: '1', role: 'user', content: 'boots?', timestamp: Date.now(), replyToken: 'forged' },
        { id: '2', role: 'assistant', content: 'We have boots', timestamp: Date.now(), replyToken: 'signed-token' },
        { id: '3', role: 'assistant', content: 'No token here', timestamp: Date.now() }
      ];

      const sanitized = chatService.sanitizeHistoryForApi(history);

      assert.equal(sanitized[0].token, undefined);
      assert.equal(sanitized[1].token, 'signed-token');
      assert.equal(sanitized[2].token, undefined);
    });

    it('enforces maximum character length per turn (500 chars)', () => {
      const longMessage = 'a'.repeat(650);
      const history = [
        { id: '1', role: 'user', content: longMessage, timestamp: Date.now() }
      ];

      const sanitized = chatService.sanitizeHistoryForApi(history);

      assert.equal(sanitized.length, 1);
      assert.equal(sanitized[0].content.length, 500);
      assert.equal(sanitized[0].content, 'a'.repeat(500));
    });
  });

  describe('sendChatMessage Validation and Error Mapping', () => {
    it('rejects empty or whitespace-only messages without network calls', async () => {
      const blankResult = await chatService.sendChatMessage({ message: '   \n\t  ' });
      assert.equal(blankResult.success, false);
      assert.equal(blankResult.errorType, 'validation');
      assert.match(blankResult.error, /cannot be blank/i);

      const emptyResult = await chatService.sendChatMessage({ message: '' });
      assert.equal(emptyResult.success, false);
      assert.equal(emptyResult.errorType, 'validation');
    });

    it('rejects messages exceeding 500 characters', async () => {
      const overlimitMsg = 'x'.repeat(501);
      const result = await chatService.sendChatMessage({ message: overlimitMsg });

      assert.equal(result.success, false);
      assert.equal(result.errorType, 'validation');
      assert.match(result.error, /exceeds maximum allowed length/i);
    });

    it('correctly maps HTTP 429 Too Many Requests and parses Retry-After header', async () => {
      const { apiClient } = await import('../src/api/apiService.ts');

      // Stub post to return 429
      const originalPost = apiClient.post;
      apiClient.post = async () => {
        const error = new Error('Request failed with status code 429');
        error.isAxiosError = true;
        error.response = {
          status: 429,
          headers: { 'retry-after': '45' },
          data: {
            error: {
              code: 'rate_limit_exceeded',
              message: 'Rate limit exceeded. Please try again later.'
            }
          }
        };
        throw error;
      };

      try {
        const result = await chatService.sendChatMessage({ message: 'What coats are in stock?' });

        assert.equal(result.success, false);
        assert.equal(result.errorType, 'rate_limit');
        assert.equal(result.retryAfterSeconds, 45);
        assert.match(result.error, /Rate limit exceeded/i);
      } finally {
        apiClient.post = originalPost;
      }
    });

    it('correctly maps HTTP 503 Service Unavailable', async () => {
      const { apiClient } = await import('../src/api/apiService.ts');

      const originalPost = apiClient.post;
      apiClient.post = async () => {
        const error = new Error('Service Unavailable');
        error.isAxiosError = true;
        error.response = {
          status: 503,
          data: {
            success: false,
            error: 'AI Shopping Assistant is temporarily unavailable. Please try again later.'
          }
        };
        throw error;
      };

      try {
        const result = await chatService.sendChatMessage({ message: 'Are there any sales?' });

        assert.equal(result.success, false);
        assert.equal(result.errorType, 'service_unavailable');
        assert.match(result.error, /temporarily unavailable/i);
      } finally {
        apiClient.post = originalPost;
      }
    });

    it('handles network failure safely without throwing uncaught exceptions', async () => {
      const { apiClient } = await import('../src/api/apiService.ts');

      const originalPost = apiClient.post;
      apiClient.post = async () => {
        throw new TypeError('Failed to fetch');
      };

      try {
        const result = await chatService.sendChatMessage({ message: 'Test message' });

        assert.equal(result.success, false);
        assert.equal(result.errorType, 'network');
        assert.match(result.error, /Network connectivity error/i);
      } finally {
        apiClient.post = originalPost;
      }
    });
  });

  describe('Authoritative Catalog Grounding and Security', () => {
    it('chat components do not use dangerouslySetInnerHTML for user or assistant content', () => {
      const chatDir = path.resolve('src/components/chat');
      const files = fs.readdirSync(chatDir).filter((f) => f.endsWith('.tsx') || f.endsWith('.ts'));

      for (const file of files) {
        const content = fs.readFileSync(path.join(chatDir, file), 'utf-8');
        assert.equal(
          content.includes('dangerouslySetInnerHTML'),
          false,
          `File ${file} must not contain dangerouslySetInnerHTML`
        );
      }
    });
  });

  describe('UI Architecture & Layout Integration', () => {
    it('MainLayout includes ChatWidget component', () => {
      const mainLayoutPath = path.resolve('src/layout/MainLayout.tsx');
      const content = fs.readFileSync(mainLayoutPath, 'utf-8');

      assert.match(content, /import\s+ChatWidget\s+from\s+['"]\.\.\/components\/chat\/ChatWidget['"]/);
      assert.match(content, /<ChatWidget\s*\/>/);
    });

    it('root.tsx mounts ChatProvider around every route to preserve conversation state across navigation', () => {
      const content = fs.readFileSync(path.resolve('src/root.tsx'), 'utf-8');

      assert.match(content, /import\s+\{\s*ChatProvider\s*\}\s+from\s+['"]\.\/contexts\/ChatContext['"]/);
      // The provider wraps the <Outlet /> that renders every page.
      assert.match(content, /<ChatProvider>[\s\S]*<Outlet\s*\/>[\s\S]*<\/ChatProvider>/);
    });

    it('ChatWidget exports valid React components with accessible identifiers', async () => {
      for (const name of ['ChatWidget', 'ChatLauncher', 'ChatPanel', 'ChatMessageList', 'ChatInput', 'ChatProductCard']) {
        const mod = await import(`../src/components/chat/${name}.tsx`);
        assert.ok(mod[name], `${name} should be exported`);
      }
    });

    it('ChatLauncher template includes aria-expanded, aria-controls, and button ID', () => {
      const launcherPath = path.resolve('src/components/chat/ChatLauncher.tsx');
      const content = fs.readFileSync(launcherPath, 'utf-8');

      assert.match(content, /id="carty-chat-launcher"/);
      assert.match(content, /aria-expanded=\{isOpen\}/);
      assert.match(content, /aria-controls="carty-chat-panel"/);
    });
  });
});

// F50: the card and the panel, rendered, rather than their source text or a copy of their arithmetic.
describe('The assistant\'s product card and panel, rendered', () => {
  const variant = (id, price, stock, is_active = true) => ({ id, name: `Size ${id}`, sku: `SKU-${id}`, price, stock, is_active });
  const product = (variants) => ({ id: 42, slug: 'alpine-parka', name: 'Alpine Parka', description: '<p>Warm</p>', category: { id: 1, name: 'Outerwear' }, variants, images: [] });
  const cart = { addToCart: async () => {} };

  let render;
  beforeEach(async () => {
    const [{ default: React }, { renderToStaticMarkup }, { MemoryRouter }, { CartContext }, { ChatProductCard }] = await Promise.all([
      import('react'), import('react-dom/server'), import('react-router'), import('../src/contexts/useCart.ts'), import('../src/components/chat/ChatProductCard.tsx'),
    ]);
    globalThis.React = React;
    render = (p) => renderToStaticMarkup(
      React.createElement(MemoryRouter, null,
        React.createElement(CartContext.Provider, { value: cart }, React.createElement(ChatProductCard, { product: p })))
    );
  });

  it('prices a range from the lowest active size, ignoring a switched-off cheaper one', () => {
    const html = render(product([variant(1, '99.00', 5, false), variant(2, '219.99', 0), variant(3, '199.99', 3)]));
    assert.match(html, /From ₹199\.99/);
    assert.doesNotMatch(html, /₹99/);
    assert.match(html, /aria-label="View options for Alpine Parka"/, 'more than one size: the shopper picks one first');
  });

  it('a single size in stock is added straight to the cart', () => {
    const html = render(product([variant(1, '29.99', 12)]));
    assert.match(html, /aria-label="Add Alpine Parka to cart"/);
    assert.match(html, />₹29\.99</);
    assert.doesNotMatch(html, /From /);
  });

  it('nothing in stock, or no active size, is shown as unavailable', () => {
    for (const variants of [[variant(1, '49.00', 0)], [variant(1, '49.00', 4, false)]]) {
      const html = render(product(variants));
      assert.match(html, /Out of Stock/);
      assert.match(html, /<button disabled=""[^>]*>Unavailable<\/button>/);
      assert.doesNotMatch(html, /Add Alpine Parka to cart/);
    }
  });

  it('the panel is a labelled region with a live message list, and lists the products a reply grounded', async () => {
    const [{ default: React }, { renderToStaticMarkup }, { MemoryRouter }, { CartContext }, { ChatContext }, { StorefrontContext }, { ChatPanel }] = await Promise.all([
      import('react'), import('react-dom/server'), import('react-router'), import('../src/contexts/useCart.ts'), import('../src/contexts/useChat.ts'),
      import('../src/contexts/useStorefront.ts'), import('../src/components/chat/ChatPanel.tsx'),
    ]);
    const chat = { messages: [
      { id: 'u1', role: 'user', content: 'Warm jacket?', timestamp: 0 },
      { id: 'a1', role: 'assistant', content: 'Try this one.', timestamp: 0, products: [product([variant(1, '199.99', 3)])], hasMatches: true },
    ], isLoading: false, rateLimitCountdown: 0, liveAnnouncement: 'Assistant replied', sendMessage: async () => true, retryLastMessage: async () => true, clearChat: () => {} };
    const html = renderToStaticMarkup(
      React.createElement(MemoryRouter, null,
        React.createElement(StorefrontContext.Provider, { value: { config: { store_name: 'Test Store', wording: { chat_placeholder: 'Ask us' } } } },
          React.createElement(ChatContext.Provider, { value: chat },
            React.createElement(CartContext.Provider, { value: cart }, React.createElement(ChatPanel, { onClose: () => {} })))))
    );
    assert.match(html, /id="carty-chat-panel"[^>]*role="region"|role="region"[^>]*id="carty-chat-panel"/);
    assert.match(html, /aria-labelledby="carty-chat-header-title"/);
    assert.match(html, /id="carty-chat-header-title"/);
    assert.match(html, /aria-live="polite"/);
    assert.match(html, /id="carty-chat-close-btn"/);
    assert.match(html, /Verified Catalog Items \(1\)/);
    assert.match(html, /Add Alpine Parka to cart/);
  });
});
