import { ImgHTMLAttributes, useState } from 'react';
import { ImageLike, PLACEHOLDER_IMAGE, pictureSources, toImageData } from '../../utils/images';

interface ResponsiveImageProps extends Omit<ImgHTMLAttributes<HTMLImageElement>, 'src' | 'srcSet'> {
    image: ImageLike;
    alt: string;
    /** How wide the image is drawn, for choosing a width, e.g. "(min-width: 1024px) 25vw, 50vw". */
    sizes: string;
    /** Above-the-fold images (the main product photo) load eagerly with high priority. */
    priority?: boolean;
    /** Shown when there is no image or it fails to load. */
    placeholder?: string;
}

// React 18 doesn't know `fetchPriority` yet; the lowercase attribute reaches the DOM as is.
const EAGER = { loading: 'eager', fetchpriority: 'high' } as { loading: 'eager' } & Record<string, string>;
const LAZY = { loading: 'lazy' } as const;

/**
 * Renders an API image as <picture>: the browser picks AVIF or WebP when it can, at the width
 * the layout needs, and falls back to JPEG/PNG. A plain URL renders as a normal <img>.
 */
export default function ResponsiveImage({
    image,
    alt,
    sizes,
    priority = false,
    placeholder = PLACEHOLDER_IMAGE,
    onError,
    ...imgProps
}: ResponsiveImageProps) {
    const [failed, setFailed] = useState(false);
    const data = toImageData(image);

    const loadingProps = priority ? EAGER : LAZY;

    if (!data || failed) {
        return <img src={placeholder} alt={alt} decoding="async" {...loadingProps} {...imgProps} />;
    }

    return (
        <picture>
            {pictureSources(data).map((source) => (
                <source key={source.type} type={source.type} srcSet={source.srcSet} sizes={sizes} />
            ))}
            <img
                src={data.url}
                srcSet={data.srcset?.fallback || undefined}
                sizes={data.srcset?.fallback ? sizes : undefined}
                width={data.width ?? undefined}
                height={data.height ?? undefined}
                alt={alt}
                decoding="async"
                {...loadingProps}
                {...imgProps}
                onError={(event) => {
                    setFailed(true);
                    onError?.(event);
                }}
            />
        </picture>
    );
}
