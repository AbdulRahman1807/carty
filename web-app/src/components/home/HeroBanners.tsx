import { useEffect, useState } from 'react';
import { Link } from 'react-router';
import { ArrowRight, ChevronLeft, ChevronRight } from 'lucide-react';
import type { Banner } from '../../api/content';
import { ROUTES } from '../../config/routes.constants';
import { pictureSources } from '../../utils/images';
import StoreLink from '../ui/StoreLink';

const ROTATE_EVERY_MS = 6000;
const PHONE = '(max-width: 767px)';

interface HeroBannersProps {
    banners: Banner[];
    storeName: string;
    tagline?: string;
}

const prefersReducedMotion = () =>
    typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;

/** A banner image: the phone image on small screens when there is one, the wide one otherwise. */
function BannerPicture({ banner, priority }: { banner: Banner; priority: boolean }) {
    const wide = banner.image;
    if (!wide) return null;
    const phone = banner.mobile_image;
    return (
        <picture>
            {phone && pictureSources(phone).map((s) => <source key={`m-${s.type}`} media={PHONE} type={s.type} srcSet={s.srcSet} sizes="100vw" />)}
            {phone?.srcset?.fallback && <source media={PHONE} srcSet={phone.srcset.fallback} sizes="100vw" />}
            {pictureSources(wide).map((s) => <source key={s.type} type={s.type} srcSet={s.srcSet} sizes="100vw" />)}
            <img
                src={wide.url}
                srcSet={wide.srcset?.fallback || undefined}
                sizes="100vw"
                alt=""
                width={wide.width ?? undefined}
                height={wide.height ?? undefined}
                decoding="async"
                loading={priority ? 'eager' : 'lazy'}
                {...(priority ? { fetchpriority: 'high' } : {})}
                className="absolute inset-0 w-full h-full object-cover"
            />
        </picture>
    );
}

/**
 * The top of the homepage: the team's live banners (rotating when there are several), or a plain
 * welcome with the store's name and tagline when there are none.
 */
export default function HeroBanners({ banners, storeName, tagline }: HeroBannersProps) {
    const [index, setIndex] = useState(0);
    const [paused, setPaused] = useState(false);
    const count = banners.length;

    useEffect(() => {
        if (count < 2 || paused || prefersReducedMotion()) return;
        const timer = window.setInterval(() => setIndex((i) => (i + 1) % count), ROTATE_EVERY_MS);
        return () => window.clearInterval(timer);
    }, [count, paused]);

    if (count === 0) {
        return (
            <section className="relative overflow-hidden bg-gradient-to-br from-neutral-900 via-primary-950 to-neutral-900 text-white">
                <div className="absolute -top-32 -right-32 w-[500px] h-[500px] bg-primary-600/20 rounded-full blur-3xl pointer-events-none" />
                <div className="relative max-w-[1400px] mx-auto px-4 lg:px-8 py-16 md:py-28">
                    <div className="max-w-2xl">
                        <h1 className="text-4xl sm:text-5xl md:text-6xl font-bold tracking-tight leading-[1.1] mb-6 text-white">Welcome to {storeName}</h1>
                        {tagline && <p className="text-lg text-slate-300 mb-10 leading-relaxed max-w-lg">{tagline}</p>}
                        <Link
                            to={ROUTES.PRODUCTS}
                            className="inline-flex items-center gap-2 px-7 py-3.5 bg-primary-500 hover:bg-primary-400 text-white text-sm font-bold rounded-xl transition-all"
                        >
                            Start shopping
                            <ArrowRight className="w-4 h-4" />
                        </Link>
                    </div>
                </div>
            </section>
        );
    }

    const current = banners[Math.min(index, count - 1)];
    const go = (step: number) => setIndex((i) => (i + step + count) % count);

    return (
        <section
            className="relative overflow-hidden bg-neutral-900 text-white"
            aria-roledescription="carousel"
            aria-label="Featured"
            onMouseEnter={() => setPaused(true)}
            onMouseLeave={() => setPaused(false)}
            onFocus={() => setPaused(true)}
            onBlur={() => setPaused(false)}
        >
            <div className="relative h-[420px] md:h-[520px]">
                {banners.map((banner, i) => (
                    <div
                        key={banner.id}
                        className={`absolute inset-0 transition-opacity duration-700 ${i === index ? 'opacity-100' : 'opacity-0 pointer-events-none'}`}
                        aria-hidden={i !== index}
                        role="group"
                        aria-roledescription="slide"
                        aria-label={`${i + 1} of ${count}: ${banner.title}`}
                    >
                        <BannerPicture banner={banner} priority={i === 0} />
                        <div className="absolute inset-0 bg-gradient-to-r from-black/60 via-black/25 to-transparent" />
                        <div className="relative h-full max-w-[1400px] mx-auto px-4 lg:px-8 flex items-center">
                            <div className="max-w-xl">
                                {i === 0 ? (
                                    <h1 className="text-3xl sm:text-5xl font-bold tracking-tight leading-tight mb-4 text-white">{banner.title}</h1>
                                ) : (
                                    <h2 className="text-3xl sm:text-5xl font-bold tracking-tight leading-tight mb-4 text-white">{banner.title}</h2>
                                )}
                                {banner.subtitle && <p className="text-base sm:text-lg text-white/85 mb-8">{banner.subtitle}</p>}
                                {banner.button_label && banner.link_url && (
                                    <StoreLink
                                        href={banner.link_url}
                                        tabIndex={i === index ? undefined : -1}
                                        className="inline-flex items-center gap-2 px-7 py-3.5 bg-white text-neutral-900 text-sm font-bold rounded-xl hover:bg-neutral-100 transition-colors"
                                    >
                                        {banner.button_label}
                                        <ArrowRight className="w-4 h-4" />
                                    </StoreLink>
                                )}
                            </div>
                        </div>
                    </div>
                ))}
            </div>

            {count > 1 && (
                <>
                    <button type="button" onClick={() => go(-1)} aria-label="Previous banner"
                        className="absolute left-3 top-1/2 -translate-y-1/2 w-10 h-10 rounded-full bg-black/30 hover:bg-black/50 flex items-center justify-center">
                        <ChevronLeft className="w-5 h-5" />
                    </button>
                    <button type="button" onClick={() => go(1)} aria-label="Next banner"
                        className="absolute right-3 top-1/2 -translate-y-1/2 w-10 h-10 rounded-full bg-black/30 hover:bg-black/50 flex items-center justify-center">
                        <ChevronRight className="w-5 h-5" />
                    </button>
                    <div className="absolute bottom-4 left-1/2 -translate-x-1/2 flex gap-2">
                        {banners.map((banner, i) => (
                            <button
                                key={banner.id}
                                type="button"
                                onClick={() => setIndex(i)}
                                aria-label={`Show banner ${i + 1}: ${banner.title}`}
                                aria-current={i === index}
                                className={`h-2 rounded-full transition-all ${i === index ? 'w-6 bg-white' : 'w-2 bg-white/50 hover:bg-white/80'}`}
                            />
                        ))}
                    </div>
                </>
            )}
            <span className="sr-only" aria-live="polite">{current.title}</span>
        </section>
    );
}
