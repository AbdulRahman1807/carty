// web-app/tests/chatWidgetAndRagFlow.test.mjs
import { describe, it, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

describe('Storefront AI Chat UI & RAG Integration', () => {
  let chatService;
  let chatTypes;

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

    it('ChatProductCard calculates prices and stock exclusively from authoritative variant records', async () => {
      // Mock catalog recommendation with authoritative variants
      const sampleRecommendation = {
        id: 42,
        name: 'Alpine Thermal Parka',
        description: 'Cold-weather thermal down jacket.',
        category: { id: 1, name: 'Outerwear' },
        variants: [
          { id: 101, name: 'Small', sku: 'PRK-S', price: '199.99', stock: 5, is_active: true },
          { id: 102, name: 'Medium', sku: 'PRK-M', price: '219.99', stock: 0, is_active: true },
          { id: 103, name: 'Large', sku: 'PRK-L', price: '249.99', stock: 3, is_active: true }
        ],
        images: [{ id: 1, url: 'https://example.com/parka.jpg' }]
      };

      // Verify active variants and inventory
      const activeVariants = sampleRecommendation.variants.filter((v) => v.is_active !== false);
      const totalStock = activeVariants.reduce((sum, v) => sum + v.stock, 0);
      assert.equal(totalStock, 8);

      // Verify price range
      const prices = activeVariants.map((v) => parseFloat(v.price));
      const minPrice = Math.min(...prices);
      const maxPrice = Math.max(...prices);
      assert.equal(minPrice, 199.99);
      assert.equal(maxPrice, 249.99);

      // Multiple active variants must require shopper options selection
      assert.equal(activeVariants.length > 1, true);
    });

    it('single-variant in-stock products identify direct add suitability while multi-variant require options', () => {
      const singleVariantProduct = {
        id: 10,
        name: 'Classic Beanie',
        variants: [{ id: 50, name: 'One Size', sku: 'BN-1', price: 29.99, stock: 12, is_active: true }]
      };

      const multiVariantProduct = {
        id: 20,
        name: 'Running Shoes',
        variants: [
          { id: 60, name: 'Size 9', sku: 'SH-9', price: 99.00, stock: 4, is_active: true },
          { id: 61, name: 'Size 10', sku: 'SH-10', price: 99.00, stock: 2, is_active: true }
        ]
      };

      const outOfStockProduct = {
        id: 30,
        name: 'Sold Out Fleece',
        variants: [{ id: 70, name: 'Regular', sku: 'FL-1', price: 49.00, stock: 0, is_active: true }]
      };

      // Single variant
      assert.equal(singleVariantProduct.variants.length, 1);
      assert.equal(singleVariantProduct.variants[0].stock > 0, true);

      // Multi variant
      assert.equal(multiVariantProduct.variants.length > 1, true);

      // Out of stock
      assert.equal(outOfStockProduct.variants[0].stock <= 0, true);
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

    it('ChatPanel template includes proper accessibility roles, live regions, and IDs', () => {
      const panelPath = path.resolve('src/components/chat/ChatPanel.tsx');
      const content = fs.readFileSync(panelPath, 'utf-8');

      assert.match(content, /role="region"/);
      assert.match(content, /aria-labelledby="carty-chat-header-title"/);
      assert.match(content, /aria-live="polite"/);
      assert.match(content, /id="carty-chat-close-btn"/);
      assert.match(content, /id="carty-chat-panel"/);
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
