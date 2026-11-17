import { Link } from 'react-router';
import { ArrowRight, BadgeCheck, Gift, Headset, Leaf, RotateCcw, ShieldCheck, Sparkles, Truck, type LucideIcon } from 'lucide-react';
import type { FeatureItem, HomeSection } from '../../api/content';
import type { Category } from '../../api/category';
import type { Product } from '../../types/product';
import { getCategoryRoute, ROUTES } from '../../config/routes.constants';
import ProductCard from '../ProductCard';
import ResponsiveImage from '../ui/ResponsiveImage';
import StoreLink from '../ui/StoreLink';

const FEATURE_ICONS: Record<string, LucideIcon> = {
    truck: Truck,
    shield: ShieldCheck,
    rotate: RotateCcw,
    headset: Headset,
    sparkles: Sparkles,
    badge: BadgeCheck,
    gift: Gift,
    leaf: Leaf,
};

function SectionHeading({ title, subtitle, viewAll }: { title: string | null; subtitle?: string | null; viewAll?: string }) {
    if (!title && !viewAll) return null;
    return (
        <div className="flex items-end justify-between gap-4 mb-8">
            <div>
                {title && <h2 className="text-2xl sm:text-3xl font-bold text-neutral-900 tracking-tight">{title}</h2>}
                {subtitle && <p className="text-neutral-600 mt-1">{subtitle}</p>}
            </div>
            {viewAll && (
                <Link to={viewAll} className="shrink-0 inline-flex items-center gap-1 text-sm font-semibold text-primary-700 hover:text-primary-800">
                    View all <ArrowRight className="w-4 h-4" />
                </Link>
            )}
        </div>
    );
}

function ProductRow({ section, products, viewAll }: { section: HomeSection; products: Product[]; viewAll: string }) {
    return (
        <section className="py-14 bg-white">
            <div className="max-w-[1400px] mx-auto px-4 lg:px-8">
                <SectionHeading title={section.title} subtitle={section.subtitle} viewAll={viewAll} />
                <div className="grid grid-cols-2 md:grid-cols-3 xl:grid-cols-4 gap-4 sm:gap-6">
                    {products.map((product) => (
                        <ProductCard
                            key={product.id}
                            id={String(product.id)}
                            slug={product.slug}
                            variantId={product.variants?.[0]?.id}
                            name={product.name}
                            price={product.variants?.[0]?.price ?? 0}
                            stock={product.variants?.[0]?.stock ?? 0}
                            category={product.category?.name ?? ''}
                            images={product.images}
                            image={product.image_url}
                        />
                    ))}
                </div>
            </div>
        </section>
    );
}

function CategoryGrid({ section, categories }: { section: HomeSection; categories: Category[] }) {
    return (
        <section className="py-14 bg-neutral-50">
            <div className="max-w-[1400px] mx-auto px-4 lg:px-8">
                <SectionHeading title={section.title} subtitle={section.subtitle} />
                <div className="grid grid-cols-2 lg:grid-cols-4 gap-4 sm:gap-6">
                    {categories.map((category) => (
                        <Link
                            key={category.id}
                            to={getCategoryRoute(category.slug)}
                            className="group relative h-48 sm:h-64 rounded-2xl overflow-hidden bg-gradient-to-br from-primary-700 to-neutral-900"
                        >
                            {category.image && (
                                <ResponsiveImage
                                    image={category.image}
                                    alt=""
                                    sizes="(min-width: 1024px) 25vw, 50vw"
                                    className="w-full h-full object-cover group-hover:scale-105 transition-transform duration-500"
                                />
                            )}
                            <div className="absolute inset-0 bg-gradient-to-t from-black/75 to-transparent" />
                            <h3 className="absolute bottom-0 p-5 text-xl sm:text-2xl font-bold text-white">{category.name}</h3>
                        </Link>
                    ))}
                </div>
            </div>
        </section>
    );
}

function Features({ section, items }: { section: HomeSection; items: FeatureItem[] }) {
    return (
        <section className="bg-white border-y border-neutral-100">
            <div className="max-w-[1400px] mx-auto px-4 lg:px-8 py-8">
                {section.title && <h2 className="sr-only">{section.title}</h2>}
                <ul className={`grid grid-cols-2 gap-6 ${items.length >= 4 ? 'lg:grid-cols-4' : items.length === 3 ? 'lg:grid-cols-3' : ''}`}>
                    {items.map((item, i) => {
                        const Icon = FEATURE_ICONS[item.icon] ?? Sparkles;
                        return (
                            <li key={i} className="flex items-start gap-3">
                                <span className="shrink-0 w-10 h-10 rounded-xl bg-primary-50 text-primary-600 flex items-center justify-center">
                                    <Icon className="w-5 h-5" aria-hidden />
                                </span>
                                <div>
                                    <p className="text-sm font-semibold text-neutral-900">{item.title}</p>
                                    {item.text && <p className="text-xs text-neutral-500 mt-0.5">{item.text}</p>}
                                </div>
                            </li>
                        );
                    })}
                </ul>
            </div>
        </section>
    );
}

function Promo({ section }: { section: HomeSection }) {
    return (
        <section className="bg-gradient-to-br from-neutral-900 via-primary-950 to-neutral-900">
            <div className="max-w-[1400px] mx-auto px-4 lg:px-8 py-14 md:py-20 text-center">
                <h2 className="text-3xl sm:text-4xl font-bold text-white tracking-tight">{section.title}</h2>
                {section.subtitle && <p className="text-slate-300 text-lg mt-4 max-w-xl mx-auto">{section.subtitle}</p>}
                {section.button_label && section.link_url && (
                    <StoreLink
                        href={section.link_url}
                        className="mt-8 inline-flex items-center gap-2 px-8 py-3.5 bg-white text-neutral-900 text-sm font-bold rounded-xl hover:bg-neutral-100 transition-colors"
                    >
                        {section.button_label}
                        <ArrowRight className="w-4 h-4" />
                    </StoreLink>
                )}
            </div>
        </section>
    );
}

/** One homepage section as arranged in Admin › Online store › Homepage. */
export default function HomeSectionView({ section }: { section: HomeSection }) {
    switch (section.kind) {
        case 'collection':
            return section.products?.length && section.collection ? (
                <ProductRow section={section} products={section.products} viewAll={`/collections/${encodeURIComponent(section.collection.slug)}`} />
            ) : null;
        case 'new_arrivals':
            return section.products?.length ? <ProductRow section={section} products={section.products} viewAll={`${ROUTES.PRODUCTS}?sort=newest`} /> : null;
        case 'categories':
            return section.categories?.length ? <CategoryGrid section={section} categories={section.categories} /> : null;
        case 'features':
            return section.items?.length ? <Features section={section} items={section.items} /> : null;
        case 'promo':
            return <Promo section={section} />;
        default:
            return null;
    }
}
