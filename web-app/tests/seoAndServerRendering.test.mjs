// Search metadata (src/lib/seo.ts), listing canonicals, the server-rendered theme, and the
// redirects that keep one address per page.
import { describe, it, afterEach } from 'node:test';
import assert from 'node:assert/strict';

const seo = await import('../src/lib/seo.ts');
const { canonicalListingPath, pageNumber, listingFilters, hasListingFilters } = await import('../src/lib/listing.ts');
const { themeVariables } = await import('../src/lib/theme.ts');
const { siteInfo } = await import('../src/lib/site.ts');

const SITE = { siteUrl: 'https://shop.example.com', storeName: 'Acme', description: '<p>Handmade &amp; local</p>', logoUrl: '/logo.png' };

const byKey = (tags, key, value) => tags.find((tag) => tag[key] === value);

const product = (overrides = {}) => ({
  id: 7,
  slug: 'linen-shirt',
  name: 'Linen Shirt',
  description: '<p>Breathable <strong>linen</strong>.</p>',
  category: { id: 1, name: 'Shirts', slug: 'shirts' },
  images: [{ url: 'https://cdn.example.com/a.jpg' }],
  variants: [{ id: 1, sku: 'LS-S', price: '1899.00', stock: 4 }],
  ...overrides,
});

describe('SEO-01 — page metadata', () => {
  it('plainText strips tags and entities and trims to a description-sized snippet on a word boundary', () => {
    assert.equal(seo.plainText('<p>Fish &amp; chips&nbsp;<b>daily</b></p>'), 'Fish & chips daily');
    // Inline tags join their text; block tags separate it.
    assert.equal(seo.plainText('<p>Pure <strong>linen</strong>.</p><ul><li>Soft</li><li>Cool</li></ul>Line<br>break'), 'Pure linen. Soft Cool Line break');
    const long = seo.plainText(`<p>${'word '.repeat(80)}</p>`);
    assert.ok(long.length <= 160, 'at most 160 characters');
    assert.ok(long.endsWith('…'));
    assert.doesNotMatch(long, /wor…$/, 'never cuts a word in half');
    assert.equal(seo.plainText(null), '');
  });

  it('absoluteUrl joins the site address and a path, and leaves absolute URLs alone', () => {
    assert.equal(seo.absoluteUrl('https://shop.example.com/', '/products'), 'https://shop.example.com/products');
    assert.equal(seo.absoluteUrl('https://shop.example.com', 'terms'), 'https://shop.example.com/terms');
    assert.equal(seo.absoluteUrl('https://shop.example.com', 'https://cdn.example.com/x.jpg'), 'https://cdn.example.com/x.jpg');
  });

  it('text with comparisons in it, as the store types it, is not cut as if it were a tag', () => {
    const typed = 'Blades 5 < 6 mm, from ₹99 > ₹0 <3';
    assert.equal(seo.plainText(typed), typed);
    assert.equal(byKey(seo.pageMeta({ ...SITE, description: typed }, { path: '/' }), 'name', 'description').content, typed);
  });

  it('pageMeta builds the title, description, canonical URL and share tags', () => {
    const tags = seo.pageMeta(SITE, { title: 'Linen Shirt', description: 'Cool shirt', path: '/products/linen-shirt', type: 'product' });

    assert.deepEqual(tags[0], { title: 'Linen Shirt | Acme' });
    assert.equal(byKey(tags, 'name', 'description').content, 'Cool shirt');
    assert.equal(byKey(tags, 'rel', 'canonical').href, 'https://shop.example.com/products/linen-shirt');
    assert.equal(byKey(tags, 'property', 'og:type').content, 'product');
    assert.equal(byKey(tags, 'property', 'og:url').content, 'https://shop.example.com/products/linen-shirt');
    // The store logo is the fallback share image, as an absolute URL.
    assert.equal(byKey(tags, 'property', 'og:image').content, 'https://shop.example.com/logo.png');
    assert.equal(byKey(tags, 'name', 'twitter:card').content, 'summary_large_image');
    assert.equal(byKey(tags, 'name', 'robots'), undefined, 'public pages are indexable');
  });

  it('pageMeta falls back to the store name and description, and keeps a full title as is', () => {
    const home = seo.pageMeta(SITE, { fullTitle: 'Acme | Handmade goods', path: '/' });
    assert.deepEqual(home[0], { title: 'Acme | Handmade goods' });
    assert.equal(byKey(home, 'name', 'description').content, 'Handmade & local');

    const bare = seo.pageMeta({ ...SITE, logoUrl: null }, { path: '/' });
    assert.deepEqual(bare[0], { title: 'Acme' });
    assert.equal(byKey(bare, 'property', 'og:image'), undefined);
    assert.equal(byKey(bare, 'name', 'twitter:card').content, 'summary');
  });

  it('pageMeta leaves out description tags when neither the page nor the store has one', () => {
    const tags = seo.pageMeta({ ...SITE, description: '' }, { path: '/' });
    assert.equal(byKey(tags, 'name', 'description'), undefined);
    assert.equal(byKey(tags, 'property', 'og:description'), undefined);
    assert.equal(byKey(tags, 'name', 'twitter:description'), undefined);
  });

  it('pageMeta marks draft stores and noindex pages, and adds JSON-LD as script tags', () => {
    const draft = seo.pageMeta({ ...SITE, noindex: true }, { path: '/' });
    assert.equal(byKey(draft, 'name', 'robots').content, 'noindex, nofollow');

    const search = seo.pageMeta(SITE, { path: '/products', noindex: true, jsonLd: [{ '@type': 'Thing' }] });
    assert.equal(byKey(search, 'name', 'robots').content, 'noindex, nofollow');
    assert.deepEqual(search.at(-1), { 'script:ld+json': { '@type': 'Thing' } });
  });

  it('privatePageMeta keeps cart, account and admin pages out of search results', () => {
    assert.deepEqual(seo.privatePageMeta('Acme', 'Cart'), [
      { title: 'Cart | Acme' },
      { name: 'robots', content: 'noindex, nofollow' },
    ]);
  });

  it('siteInfo reads the store settings and keeps a draft or unreachable store out of search', () => {
    const published = siteInfo({ draft: false, storefront: { organization: {}, storefront_config: { store_name: 'Acme', site_url: 'https://shop.example.com', logo: { url: '/l.png' } } } });
    assert.equal(published.storeName, 'Acme');
    assert.equal(published.siteUrl, 'https://shop.example.com');
    assert.equal(published.logoUrl, '/l.png');
    assert.equal(published.noindex, false);

    assert.equal(siteInfo({ draft: true, storefront: null }).noindex, true);
    assert.equal(siteInfo(undefined).noindex, true);
  });
});

describe('SEO-02 — structured data (schema.org JSON-LD)', () => {
  it('productJsonLd describes a single-price product as an Offer with stock availability', () => {
    const data = seo.productJsonLd(product(), SITE, '/products/linen-shirt');

    assert.equal(data['@type'], 'Product');
    assert.equal(data.url, 'https://shop.example.com/products/linen-shirt');
    assert.equal(data.description, 'Breathable linen.');
    assert.deepEqual(data.image, ['https://cdn.example.com/a.jpg']);
    assert.equal(data.sku, 'LS-S');
    assert.equal(data.category, 'Shirts');
    assert.deepEqual(data.offers, {
      '@type': 'Offer',
      priceCurrency: 'INR',
      price: '1899.00',
      availability: 'https://schema.org/InStock',
      itemCondition: 'https://schema.org/NewCondition',
      url: 'https://shop.example.com/products/linen-shirt',
    });
    assert.equal(data.aggregateRating, undefined, 'no rating without reviews');
  });

  it('productJsonLd uses an AggregateOffer price range for variants at different prices', () => {
    const data = seo.productJsonLd(product({
      variants: [
        { id: 1, sku: 'S', price: '999', stock: 0 },
        { id: 2, sku: 'L', price: '1299.5', stock: 0 },
      ],
      reviews_count: 3,
      average_rating: '4.333',
    }), SITE, '/products/linen-shirt');

    assert.equal(data.offers['@type'], 'AggregateOffer');
    assert.equal(data.offers.lowPrice, '999.00');
    assert.equal(data.offers.highPrice, '1299.50');
    assert.equal(data.offers.offerCount, 2);
    assert.equal(data.offers.availability, 'https://schema.org/OutOfStock');
    assert.deepEqual(data.aggregateRating, { '@type': 'AggregateRating', ratingValue: '4.3', reviewCount: 3 });
  });

  it('productJsonLd ignores switched-off sizes: their price and stock are not on offer', () => {
    const data = seo.productJsonLd(product({
      variants: [
        { id: 1, sku: 'XS', price: '99', stock: 9, is_active: false },
        { id: 2, sku: 'M', price: '1899', stock: 0, is_active: true },
      ],
    }), SITE, '/products/linen-shirt');

    assert.equal(data.offers['@type'], 'Offer');
    assert.equal(data.offers.price, '1899.00');
    assert.equal(data.offers.availability, 'https://schema.org/OutOfStock');
    assert.equal(data.sku, 'M');
  });

  it('breadcrumbJsonLd numbers the trail from 1 with absolute URLs', () => {
    const data = seo.breadcrumbJsonLd(SITE, [{ name: 'Home', path: '/' }, { name: 'Shirts', path: '/categories/shirts' }]);

    assert.equal(data['@type'], 'BreadcrumbList');
    assert.deepEqual(data.itemListElement[1], { '@type': 'ListItem', position: 2, name: 'Shirts', item: 'https://shop.example.com/categories/shirts' });
  });

  it('storeJsonLd describes the organization and the site search', () => {
    const [organization, website] = seo.storeJsonLd(SITE, { email: 'help@example.com' });

    assert.equal(organization['@type'], 'Organization');
    assert.equal(organization.logo, 'https://shop.example.com/logo.png');
    assert.deepEqual(organization.contactPoint, { '@type': 'ContactPoint', contactType: 'customer service', email: 'help@example.com' });
    assert.equal(website.potentialAction.target, 'https://shop.example.com/products?search={search_term_string}');
  });

  it('itemListJsonLd lists the products on a category or collection page by their slug URLs', () => {
    const data = seo.itemListJsonLd(SITE, 'Shirts', '/categories/shirts', [product(), product({ slug: 'oxford-shirt', name: 'Oxford Shirt' })]);

    assert.equal(data['@type'], 'CollectionPage');
    assert.equal(data.url, 'https://shop.example.com/categories/shirts');
    assert.deepEqual(data.mainEntity.itemListElement.map((item) => item.url), [
      'https://shop.example.com/products/linen-shirt',
      'https://shop.example.com/products/oxford-shirt',
    ]);
  });
});

describe('SEO-03 — listing canonicals and pagination', () => {
  it('pageNumber reads ?page and treats anything invalid as page 1', () => {
    assert.equal(pageNumber(new URL('https://x/products?page=3')), 3);
    assert.equal(pageNumber(new URL('https://x/products?page=0')), 1);
    assert.equal(pageNumber(new URL('https://x/products?page=abc')), 1);
    assert.equal(pageNumber(new URL('https://x/products')), 1);
  });

  it('listingFilters reads the price range and availability, ignoring anything that is not an amount', () => {
    assert.deepEqual(listingFilters(new URLSearchParams('min_price=500&max_price=1999.50&in_stock=1')), { minPrice: '500', maxPrice: '1999.50', inStock: true, brands: [], topRated: false });
    assert.deepEqual(listingFilters(new URLSearchParams('brand=Acme, Zed&min_rating=4')), { minPrice: null, maxPrice: null, inStock: false, brands: ['Acme', 'Zed'], topRated: true });
    assert.equal(hasListingFilters(listingFilters(new URLSearchParams('brand=Acme'))), true);
    const junk = listingFilters(new URLSearchParams('min_price=-5&max_price=abc&in_stock=yes'));
    assert.deepEqual(junk, { minPrice: null, maxPrice: null, inStock: false, brands: [], topRated: false });
    assert.equal(hasListingFilters(junk), false);
    assert.equal(hasListingFilters(listingFilters(new URLSearchParams('max_price=0'))), true);
  });

  it('canonicalListingPath drops sort and search but keeps the page number', () => {
    assert.equal(canonicalListingPath('/products', '?sort=price_asc&search=shirt'), '/products');
    assert.equal(canonicalListingPath('/categories/shirts', '?sort=newest&page=2'), '/categories/shirts?page=2');
    assert.equal(canonicalListingPath('/products', '?page=1'), '/products');
  });
});

describe('SEO-04 — server-rendered theme', () => {
  it('themeVariables produces the CSS variables rendered on <html>', () => {
    assert.deepEqual(themeVariables({
      colors: { primary: '#7c3aed', accent: '#ec4899', neutral: '#171717' },
      typography: { font_family: 'Inter', heading_font: 'Outfit' },
    }), {
      '--brand-primary': '#7c3aed',
      '--color-primary-500': '124 58 237',
      '--brand-accent': '#ec4899',
      '--color-accent-500': '236 72 153',
      '--brand-neutral': '#171717',
      '--brand-font': "'Inter', sans-serif",
      '--brand-heading-font': "'Outfit', sans-serif",
    });
    assert.deepEqual(themeVariables({}), {});
  });

  it("the document's <head> has MUI's style insertion point, so MUI adds nothing before hydration", async () => {
    // Without it, MUI's style engine prepends the tag to <head> when it loads, the document no
    // longer matches the server's, React re-renders it from scratch and the data grids lose
    // their styles (they are written into the discarded <head>).
    const fs = await import('node:fs');
    const root = fs.readFileSync(new URL('../src/root.tsx', import.meta.url), 'utf-8');
    const head = root.slice(root.indexOf('<head>'), root.indexOf('</head>'));
    assert.match(head, /<meta name="emotion-insertion-point" content="" \/>/);
  });
});

describe('SEO-05 — one address per page (permanent redirects and real 404s)', () => {
  const realFetch = globalThis.fetch;
  afterEach(() => { globalThis.fetch = realFetch; });

  const jsonResponse = (status, body) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
  const thrown = async (promise) => {
    try { await promise; } catch (error) { return error; }
    assert.fail('expected the loader to throw');
  };

  it('old shorthand addresses redirect permanently to their pages', async () => {
    const { loader } = await import('../src/routes/redirect.tsx');
    const cases = {
      'https://shop.example.com/admin': '/admin/dashboard',
      'https://shop.example.com/admin/payments/': '/admin/settings?tab=payments',
      'https://shop.example.com/merchant/signup': '/login',
    };
    for (const [url, target] of Object.entries(cases)) {
      const response = await thrown(Promise.resolve().then(() => loader({ request: new Request(url), url: new URL(url), params: {} })));
      assert.equal(response.status, 301, url);
      assert.equal(response.headers.get('Location'), target, url);
    }
  });

  it('a product opened by an old slug or id redirects permanently to its current address, keeping the query', async () => {
    const { loader } = await import('../src/routes/product.tsx');
    globalThis.fetch = async () => jsonResponse(200, { success: true, data: product() });

    const response = await thrown(loader({ request: new Request('https://shop.example.com/products/old-name?ref=mail'), url: new URL('https://shop.example.com/products/old-name?ref=mail'), params: { slug: 'old-name' } }));
    assert.equal(response.status, 301);
    assert.equal(response.headers.get('Location'), '/products/linen-shirt?ref=mail');

    // Opened inside the app, the request is the data request; its internal parameters stay out.
    const fromApp = await thrown(loader({ request: new Request('https://shop.example.com/products/old-name.data?ref=mail&_routes=routes%2Fproduct'), url: new URL('https://shop.example.com/products/old-name?ref=mail'), params: { slug: 'old-name' } }));
    assert.equal(fromApp.headers.get('Location'), '/products/linen-shirt?ref=mail');

    const current = await loader({ request: new Request('https://shop.example.com/products/linen-shirt'), url: new URL('https://shop.example.com/products/linen-shirt'), params: { slug: 'linen-shirt' } });
    assert.equal(current.product.slug, 'linen-shirt');
  });

  it('a product the API does not show (missing, or a closed store) answers with a 404', async () => {
    const { loader } = await import('../src/routes/product.tsx');
    for (const status of [404, 403]) {
      globalThis.fetch = async () => jsonResponse(status, { success: false, error: 'nope' });
      const error = await thrown(loader({ request: new Request('https://shop.example.com/products/x'), url: new URL('https://shop.example.com/products/x'), params: { slug: 'x' } }));
      assert.equal(error.init?.status, 404, `API ${status}`);
    }
  });

  it('server-side API calls forward the shopper cookie and client address', async () => {
    const { apiGet } = await import('../src/lib/api.server.ts');
    let seen;
    globalThis.fetch = async (url, init) => { seen = { url: String(url), headers: init.headers }; return jsonResponse(200, { data: [] }); };

    await apiGet(new Request('https://shop.example.com/products', {
      headers: { Cookie: 'session=abc', 'X-Forwarded-For': '203.0.113.9' },
    }), '/products', { page: 2, search: '' });

    assert.match(seen.url, /\/api\/v1\/products\?page=2$/);
    assert.equal(seen.headers.Cookie, 'session=abc');
    assert.equal(seen.headers['X-Forwarded-For'], '203.0.113.9');
  });
});
