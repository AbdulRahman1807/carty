import type { MetaDescriptor } from 'react-router';
import type { Product } from '../types/product';
import { firstImage, type ImageLike } from '../utils/images';
import { paiseToDecimal, toPaise, type Money } from './money';
import { activeVariants } from './productVariants';

/**
 * Search and share metadata for storefront pages: the title and description, a canonical URL,
 * Open Graph / Twitter tags for link previews (WhatsApp, Facebook, X), and schema.org JSON-LD
 * for rich results. Route modules call these from their `meta` export.
 */

export interface SiteInfo {
    /** The storefront's public address, e.g. https://shop.example.com (from the API). */
    siteUrl: string;
    storeName: string;
    /** The store's description: the fallback for pages without their own. */
    description?: string;
    /** A draft store is not indexed. */
    noindex?: boolean;
    /** The store logo, the share image for pages without their own. */
    logoUrl?: string | null;
}

export interface PageSeo {
    /** The page's own title; the store name is appended ("Desk Lamp | Acme"). */
    title?: string;
    /** A complete title used as is (the homepage: "Acme | Handmade linen"). */
    fullTitle?: string;
    description?: string;
    /** Path of the canonical URL, e.g. /products/linen-shirt (query strings are left out). */
    path: string;
    image?: string | null;
    type?: 'website' | 'product' | 'article';
    noindex?: boolean;
    jsonLd?: Record<string, unknown>[];
}

const DESCRIPTION_LENGTH = 160;

/** Tags that start a new line of text; other tags (bold, links) sit inside a sentence. */
const BLOCK_TAG = /<\/?(?:p|div|br|li|ul|ol|h[1-6]|blockquote|tr|td|th|table|section|article|hr)\b[^>]*>/gi;

/** Visible text of (sanitized) HTML, trimmed to a search-result-sized description. */
export function plainText(html: string | null | undefined, max = DESCRIPTION_LENGTH): string {
    const text = (html ?? '')
        .replace(BLOCK_TAG, ' ')
        // Only what HTML reads as a tag: "5 < 6 > 4", typed as plain text, is kept.
        .replace(/<[a-z/!][^>]*>/gi, '')
        .replace(/&nbsp;/g, ' ')
        .replace(/&amp;/g, '&')
        .replace(/&lt;/g, '<')
        .replace(/&gt;/g, '>')
        .replace(/&quot;/g, '"')
        .replace(/&#39;/g, "'")
        .replace(/\s+/g, ' ')
        .trim();
    if (text.length <= max) return text;
    const cut = text.slice(0, max - 1);
    return `${cut.slice(0, Math.max(cut.lastIndexOf(' '), max - 20)).trimEnd()}…`;
}

export function absoluteUrl(siteUrl: string, path: string): string {
    if (/^https?:\/\//.test(path)) return path;
    return `${siteUrl.replace(/\/$/, '')}${path.startsWith('/') ? path : `/${path}`}`;
}

export function pageMeta(site: SiteInfo, page: PageSeo): MetaDescriptor[] {
    const title = page.fullTitle || (page.title ? `${page.title} | ${site.storeName}` : site.storeName);
    const description = page.description || plainText(site.description);
    const url = absoluteUrl(site.siteUrl, page.path);
    const image = page.image || site.logoUrl || undefined;
    const tags: MetaDescriptor[] = [
        { title },
        { tagName: 'link', rel: 'canonical', href: url },
        { property: 'og:site_name', content: site.storeName },
        { property: 'og:type', content: page.type ?? 'website' },
        { property: 'og:title', content: page.title || site.storeName },
        { property: 'og:url', content: url },
        { name: 'twitter:card', content: image ? 'summary_large_image' : 'summary' },
        { name: 'twitter:title', content: page.title || site.storeName },
    ];
    // With no description, search engines write their own snippet; an empty tag would be worse.
    if (description) {
        tags.splice(1, 0, { name: 'description', content: description });
        tags.push({ property: 'og:description', content: description }, { name: 'twitter:description', content: description });
    }
    if (image) {
        tags.push({ property: 'og:image', content: absoluteUrl(site.siteUrl, image) });
        tags.push({ name: 'twitter:image', content: absoluteUrl(site.siteUrl, image) });
    }
    if (site.noindex || page.noindex) tags.push({ name: 'robots', content: 'noindex, nofollow' });
    (page.jsonLd ?? []).forEach((data) => tags.push({ 'script:ld+json': data }));
    return tags;
}

/** For pages that should never appear in search: cart, checkout, account, admin. */
export function privatePageMeta(storeName: string, title: string): MetaDescriptor[] {
    return [{ title: `${title} | ${storeName}` }, { name: 'robots', content: 'noindex, nofollow' }];
}

// ─────────────────────────── schema.org (JSON-LD)

const imageUrl = (image: ImageLike): string | undefined => {
    if (!image) return undefined;
    return typeof image === 'string' ? image : image.url;
};

/** Variant prices in paise, skipping variants without one. */
export function pricesInPaise(variants: ReadonlyArray<{ price?: Money | null }>): number[] {
    return variants
        .filter((v) => v.price !== null && v.price !== undefined && String(v.price).trim() !== '')
        .map((v) => toPaise(v.price));
}

export function productJsonLd(product: Product, site: SiteInfo, path: string): Record<string, unknown> {
    const url = absoluteUrl(site.siteUrl, path);
    const variants = activeVariants(product.variants);
    const prices = pricesInPaise(variants);
    const inStock = variants.some((v) => Number(v.stock) > 0);
    const availability = `https://schema.org/${inStock ? 'InStock' : 'OutOfStock'}`;
    const images = (product.images ?? []).map(imageUrl).filter((u): u is string => !!u);

    const offers = prices.length > 1 && Math.min(...prices) !== Math.max(...prices)
        ? {
            '@type': 'AggregateOffer',
            priceCurrency: 'INR',
            lowPrice: paiseToDecimal(Math.min(...prices)),
            highPrice: paiseToDecimal(Math.max(...prices)),
            offerCount: prices.length,
            availability,
            url,
        }
        : {
            '@type': 'Offer',
            priceCurrency: 'INR',
            price: paiseToDecimal(prices[0] ?? 0),
            availability,
            itemCondition: 'https://schema.org/NewCondition',
            url,
        };

    const data: Record<string, unknown> = {
        '@context': 'https://schema.org',
        '@type': 'Product',
        name: product.name,
        url,
        description: plainText(product.description, 5000) || undefined,
        image: images.length ? images : undefined,
        sku: variants[0]?.sku || undefined,
        category: product.category?.name,
        offers,
    };
    if (product.reviews_count && product.reviews_count > 0 && product.average_rating) {
        data.aggregateRating = {
            '@type': 'AggregateRating',
            ratingValue: Number(product.average_rating).toFixed(1),
            reviewCount: product.reviews_count,
        };
    }
    return data;
}

export function breadcrumbJsonLd(site: SiteInfo, crumbs: { name: string; path: string }[]): Record<string, unknown> {
    return {
        '@context': 'https://schema.org',
        '@type': 'BreadcrumbList',
        itemListElement: crumbs.map((crumb, index) => ({
            '@type': 'ListItem',
            position: index + 1,
            name: crumb.name,
            item: absoluteUrl(site.siteUrl, crumb.path),
        })),
    };
}

/** The store as an organization, and the site with a search box (sitelinks search). */
export function storeJsonLd(site: SiteInfo, contact?: { email?: string | null; phone?: string | null }): Record<string, unknown>[] {
    const home = absoluteUrl(site.siteUrl, '/');
    const organization: Record<string, unknown> = {
        '@context': 'https://schema.org',
        '@type': 'Organization',
        name: site.storeName,
        url: home,
    };
    if (site.logoUrl) organization.logo = absoluteUrl(site.siteUrl, site.logoUrl);
    if (contact?.email || contact?.phone) {
        organization.contactPoint = {
            '@type': 'ContactPoint',
            contactType: 'customer service',
            ...(contact.email ? { email: contact.email } : {}),
            ...(contact.phone ? { telephone: contact.phone } : {}),
        };
    }
    return [
        organization,
        {
            '@context': 'https://schema.org',
            '@type': 'WebSite',
            name: site.storeName,
            url: home,
            potentialAction: {
                '@type': 'SearchAction',
                target: `${absoluteUrl(site.siteUrl, '/products')}?search={search_term_string}`,
                'query-input': 'required name=search_term_string',
            },
        },
    ];
}

/** A list page (collection or category) and the products on it. */
export function itemListJsonLd(site: SiteInfo, name: string, path: string, products: Product[]): Record<string, unknown> {
    return {
        '@context': 'https://schema.org',
        '@type': 'CollectionPage',
        name,
        url: absoluteUrl(site.siteUrl, path),
        mainEntity: {
            '@type': 'ItemList',
            itemListElement: products.map((product, index) => ({
                '@type': 'ListItem',
                position: index + 1,
                url: absoluteUrl(site.siteUrl, `/products/${product.slug}`),
                name: product.name,
            })),
        },
    };
}

/** The first image of a product, for share previews. */
export const productShareImage = (product: Product): string | undefined => firstImage(product.images)?.url;
