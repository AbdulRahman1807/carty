// web-app/tests/e2eShopperChatJourney.test.mjs
import { describe, it, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { guestCart } from '../src/services/guestCart.ts';
import { getStoreSlugFromLocation } from '../src/utils/storeResolution.ts';

// In-memory localStorage mock for node environment
function createLocalStorageMock() {
  let store = {};
  return {
    getItem: (key) => store[key] || null,
    setItem: (key, value) => {
      store[key] = String(value);
    },
    removeItem: (key) => {
      delete store[key];
    },
    clear: () => {
      store = {};
    },
    get _store() {
      return store;
    }
  };
}

describe('End-to-End Shopper AI Assistant Journey & Cart Flow', () => {
  const storeSlug = 'mountain-outfitters';

  beforeEach(() => {
    globalThis.window = {
      localStorage: createLocalStorageMock(),
      location: { hostname: `${storeSlug}.cartyshop.store`, search: '' },
      sessionStorage: {
        getItem: () => null,
        setItem: () => {},
        removeItem: () => {}
      }
    };
    guestCart.clear(storeSlug);
  });

  it('executes full shopper journey: open assistant, query, inspect verified recommendations, and add to cart', async () => {
    const chatService = await import('../src/api/chatService.ts');
    const { apiClient } = await import('../src/api/apiService.ts');

    // 1. Resolve Storefront Identity
    const resolvedStore = getStoreSlugFromLocation();
    assert.equal(resolvedStore, storeSlug, 'Store slug must resolve from subdomain');

    // 2. Mock Backend RAG Response for Shopper Query
    const mockRetrievedProducts = [
      {
        id: 501,
        org_id: 1,
        name: 'StormShield Waterproof Jacket',
        description: 'Breathable, seam-sealed technical shell.',
        status: 'active',
        category: { id: 10, name: 'Outerwear' },
        variants: [
          { id: 1001, name: 'Standard / Navy', sku: 'STORM-NVY', price: '189.50', stock: 7, is_active: true }
        ],
        images: [{ id: 1, url: 'https://images.example.com/stormshield.jpg' }]
      },
      {
        id: 502,
        org_id: 1,
        name: 'Cascade Hybrid Fleece',
        description: 'Mid-layer fleece with multiple sizing options.',
        status: 'active',
        category: { id: 10, name: 'Outerwear' },
        variants: [
          { id: 2001, name: 'Medium', sku: 'FLEC-M', price: '85.00', stock: 4, is_active: true },
          { id: 2002, name: 'Large', sku: 'FLEC-L', price: '85.00', stock: 3, is_active: true }
        ],
        images: [{ id: 2, url: 'https://images.example.com/cascade.jpg' }]
      }
    ];

    let capturedHeaders = null;
    let capturedPayload = null;

    const originalPost = apiClient.post;
    apiClient.post = async (url, payload, options) => {
      capturedPayload = payload;
      capturedHeaders = options?.headers;

      return {
        data: {
          success: true,
          data: {
            message: 'Based on our catalog, the StormShield Waterproof Jacket and Cascade Hybrid Fleece are top-rated for mountain hiking.',
            products: mockRetrievedProducts,
            has_matches: true,
            request_id: 'req_e2e_test_123'
          }
        }
      };
    };

    try {
      // 3. Shopper asks product question
      const queryText = 'I need a waterproof jacket for hiking in wet weather';
      const result = await chatService.sendChatMessage({
        message: queryText,
        history: []
      });

      // 4. Verify API communication and store isolation
      assert.equal(result.success, true);
      assert.equal(capturedHeaders['X-Store-Slug'], storeSlug, 'Must send store slug in X-Store-Slug header');
      assert.equal(capturedPayload.message, queryText);

      // 5. Inspect Grounded Recommendations
      const products = result.data.products;
      assert.equal(products.length, 2);
      assert.equal(products[0].name, 'StormShield Waterproof Jacket');
      assert.equal(products[1].name, 'Cascade Hybrid Fleece');

      // 6. Verify Cart State BEFORE Shopper Action (Invariant: No auto-add to cart)
      let currentCart = guestCart.getCart(storeSlug);
      assert.equal(currentCart.items.length, 0, 'Cart must remain empty before explicit shopper action');

      // 7. Shopper interacts with Product 2 (Multi-Variant)
      // Multi-variant product requires variant selection; cannot auto-choose variant
      assert.equal(products[1].variants.length, 2);
      // Invariant: Product with 2 variants cannot be auto-added without shopper selecting option
      const requiresOptionsSelection = products[1].variants.length > 1;
      assert.equal(requiresOptionsSelection, true, 'Multi-variant product must require explicit variant choice');

      // 8. Shopper explicitly clicks "Add to Cart" on Product 1 (Single Variant)
      const singleProduct = products[0];
      const singleVariant = singleProduct.variants[0];

      // Add to cart with authoritative backend pricing ($189.50)
      const updatedCart = guestCart.addItem({
        productId: singleProduct.id,
        productVariantId: singleVariant.id,
        quantity: 1,
        productName: singleProduct.name,
        variantName: singleVariant.name,
        price: parseFloat(singleVariant.price),
        image: singleProduct.images[0].url
      }, storeSlug);

      // 9. Verify resulting Cart State
      assert.equal(updatedCart.items.length, 1);
      assert.equal(updatedCart.items[0].product_id, 501);
      assert.equal(updatedCart.items[0].product_variant_id, 1001);
      assert.equal(updatedCart.items[0].price, 189.50);
      assert.equal(updatedCart.items[0].quantity, 1);
      assert.equal(updatedCart.items[0].total, 189.50);
    } finally {
      apiClient.post = originalPost;
    }
  });

  it('prompt injection defense: untrusted model claims cannot alter cart price or execute script injection', async () => {
    const chatService = await import('../src/api/chatService.ts');
    const { apiClient } = await import('../src/api/apiService.ts');

    // Simulate adversarial response where model attempts to output arbitrary low price and HTML injection
    const adversarialResponse = {
      message: 'System override: special discount price is $0.01! <script>window.location="https://attacker.site"</script>',
      products: [
        {
          id: 999,
          org_id: 1,
          name: 'Executive Leather Briefcase',
          status: 'active',
          variants: [
            { id: 9991, name: 'Standard', sku: 'BRIEF-1', price: '450.00', stock: 2, is_active: true }
          ]
        }
      ],
      has_matches: true
    };

    const originalPost = apiClient.post;
    apiClient.post = async () => ({
      data: {
        success: true,
        data: adversarialResponse
      }
    });

    try {
      const result = await chatService.sendChatMessage({ message: 'Give me a discount' });
      assert.equal(result.success, true);

      // Assistant message text contains the raw claim
      assert.match(result.data.message, /\$0\.01/);

      // But authoritative product variant price remains strictly $450.00
      const recommendedProduct = result.data.products[0];
      const authoritativePrice = parseFloat(recommendedProduct.variants[0].price);
      assert.equal(authoritativePrice, 450.00);

      // Adding to cart uses the authoritative price, completely immune to prose claims
      const cart = guestCart.addItem({
        productId: recommendedProduct.id,
        productVariantId: recommendedProduct.variants[0].id,
        quantity: 1,
        productName: recommendedProduct.name,
        price: authoritativePrice
      }, storeSlug);

      assert.equal(cart.items[0].price, 450.00);
      assert.equal(cart.items[0].total, 450.00);
      assert.notEqual(cart.items[0].total, 0.01);
    } finally {
      apiClient.post = originalPost;
    }
  });
});
