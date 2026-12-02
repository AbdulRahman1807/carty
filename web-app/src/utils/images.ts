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

/** One image for the full-screen viewer: every size of one format, largest last. */
export interface ZoomSlide {
    src: string;
    alt: string;
    width?: number;
    height?: number;
    srcSet?: { src: string; width: number; height: number }[];
}

/**
 * The full-screen viewer (ImageZoom) draws a plain <img>, so it gets one format: WebP when the
 * image has it (every current browser), otherwise the JPEG/PNG fallback. Heights follow from the
 * picture's proportions; without them the viewer just uses `src`.
 */
export const zoomSlide = (image: ResponsiveImageData, alt: string): ZoomSlide => {
    const list = image.srcset?.webp || image.srcset?.fallback || '';
    const ratio = image.width && image.height ? image.height / image.width : null;
    const sizes = list
        .split(',')
        .map((entry) => entry.trim().split(/\s+/))
        .filter(([url, width]) => url && /^\d+w$/.test(width ?? ''))
        .map(([url, width]) => ({ src: url, width: parseInt(width, 10) }))
        .sort((a, b) => a.width - b.width);

    if (!ratio || sizes.length === 0) return { src: image.url, alt };

    const srcSet = sizes.map((size) => ({ ...size, height: Math.round(size.width * ratio) }));
    const largest = srcSet[srcSet.length - 1];
    return { src: largest.src, alt, width: largest.width, height: largest.height, srcSet };
};
