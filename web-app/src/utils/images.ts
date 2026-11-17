/**
 * Images as the API sends them (backend ResponsiveImage): one picture in several widths and
 * formats. `srcset` holds "url 320w, url 640w, …" per format; `url` is a safe default and
 * `thumbnail_url` a small version for lists, carts and search suggestions.
 */
export interface ResponsiveImageData {
    id?: number | string;
    url: string;
    thumbnail_url?: string;
    width?: number | null;
    height?: number | null;
    srcset?: {
        avif?: string;
        webp?: string;
        fallback?: string;
    };
}

/** Anything the API or local state may hold for an image: the full object or just a URL. */
export type ImageLike = ResponsiveImageData | string | null | undefined;

export const PLACEHOLDER_IMAGE =
    'https://images.pexels.com/photos/90946/pexels-photo-90946.jpeg?auto=compress&cs=tinysrgb&w=400';

/** Normalises an image value; a bare URL becomes an image with no responsive sources. */
export const toImageData = (image: ImageLike): ResponsiveImageData | null => {
    if (!image) return null;
    if (typeof image === 'string') return image ? { url: image } : null;
    return image.url ? image : null;
};

/** The first usable image in a list (products send `images`). */
export const firstImage = (images: ImageLike[] | null | undefined): ResponsiveImageData | null =>
    (images ?? []).map(toImageData).find((image): image is ResponsiveImageData => image !== null) ?? null;

/** A small URL for thumbnails, falling back to the default URL. */
export const thumbnailUrl = (image: ImageLike): string | undefined => {
    const data = toImageData(image);
    return data ? data.thumbnail_url || data.url : undefined;
};

/** <source> entries for a <picture>, most efficient format first; empty for a plain URL. */
export const pictureSources = (image: ResponsiveImageData): { type: string; srcSet: string }[] => {
    const sources: { type: string; srcSet: string }[] = [];
    if (image.srcset?.avif) sources.push({ type: 'image/avif', srcSet: image.srcset.avif });
    if (image.srcset?.webp) sources.push({ type: 'image/webp', srcSet: image.srcset.webp });
    return sources;
};
