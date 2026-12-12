import { useId, useState } from 'react';
import { PRICE_FILTER_FORMAT, type BrandFacet, type ListingFilters } from '../../lib/listing';
import { toPaise } from '../../lib/money';

interface Props {
    filters: ListingFilters;
    /** The brands to pick from; none hides the brand filter. */
    brands: BrandFacet[];
    /** Changes to the listing address; null removes a parameter. */
    onChange: (changes: Record<string, string | null>) => void;
}

const inputClass = 'w-full h-10 rounded-xl border border-neutral-200 bg-neutral-50 pl-7 pr-2 text-sm font-medium text-neutral-900 focus:bg-white focus:outline-hidden focus:ring-2 focus:ring-primary-500';

/**
 * The price range, availability, rating and brand filters on product listings. The range applies
 * on its button (or Enter), not while typing; the others apply at once.
 */
export default function ListingFilterControls({ filters, brands, onChange }: Props) {
    const id = useId();
    const [min, setMin] = useState(filters.minPrice ?? '');
    const [max, setMax] = useState(filters.maxPrice ?? '');
    const [error, setError] = useState<string | null>(null);

    // Follows the address (back button, "Clear"): when the range in it changes, the boxes show it.
    const addressRange = `${filters.minPrice ?? ''}-${filters.maxPrice ?? ''}`;
    const [shownRange, setShownRange] = useState(addressRange);
    if (shownRange !== addressRange) {
        setShownRange(addressRange);
        setMin(filters.minPrice ?? '');
        setMax(filters.maxPrice ?? '');
        setError(null);
    }

    const applyPrice = (e: React.FormEvent) => {
        e.preventDefault();
        const [from, to] = [min.trim(), max.trim()];
        if ([from, to].some((value) => value !== '' && !PRICE_FILTER_FORMAT.test(value))) {
            return setError('Enter amounts in rupees, like 500.');
        }
        if (from && to && toPaise(from) > toPaise(to)) {
            return setError('The lowest price is more than the highest.');
        }
        setError(null);
        onChange({ min_price: from || null, max_price: to || null });
    };

    // A picked brand stays listed even when the other filters leave it no products.
    const listed = [...brands, ...filters.brands
        .filter((picked) => !brands.some((brand) => brand.value.toLowerCase() === picked.toLowerCase()))
        .map((picked) => ({ value: picked, count: 0 }))];
    const isPicked = (brand: BrandFacet) => filters.brands.some((picked) => picked.toLowerCase() === brand.value.toLowerCase());
    const toggleBrand = (brand: BrandFacet) => {
        const next = isPicked(brand)
            ? filters.brands.filter((picked) => picked.toLowerCase() !== brand.value.toLowerCase())
            : [...filters.brands, brand.value];
        onChange({ brand: next.length ? next.join(',') : null });
    };

    return (
        <>
            <form onSubmit={applyPrice} className="p-5 border-b border-neutral-100" noValidate>
                <fieldset>
                    <legend className="text-xs font-bold uppercase tracking-wider text-neutral-500 mb-3">Price</legend>
                    <div className="flex items-center gap-2">
                        {([['min', 'Min', min, setMin], ['max', 'Max', max, setMax]] as const).map(([name, label, value, setValue]) => (
                            <div key={name} className="relative flex-1 min-w-0">
                                <label htmlFor={`${id}-${name}`} className="sr-only">{label} price in rupees</label>
                                <span className="absolute left-3 top-1/2 -translate-y-1/2 text-sm text-neutral-400" aria-hidden="true">₹</span>
                                <input id={`${id}-${name}`} inputMode="decimal" placeholder={label} value={value} onChange={(e) => setValue(e.target.value)} className={inputClass} />
                            </div>
                        ))}
                        <button type="submit" className="h-10 rounded-xl bg-neutral-900 px-3 text-sm font-bold text-white hover:bg-neutral-700">Go</button>
                    </div>
                    {error && <p role="alert" className="mt-2 text-xs text-red-600">{error}</p>}
                </fieldset>
            </form>
            <div className="p-5 border-b border-neutral-100">
                <label className="flex items-center gap-3 cursor-pointer text-sm font-medium text-neutral-700">
                    <input
                        type="checkbox"
                        checked={filters.inStock}
                        onChange={(e) => onChange({ in_stock: e.target.checked ? '1' : null })}
                        className="w-5 h-5 rounded border-neutral-300 text-primary-600 focus:ring-primary-500"
                    />
                    In stock only
                </label>
                <label className="mt-3 flex items-center gap-3 cursor-pointer text-sm font-medium text-neutral-700">
                    <input
                        type="checkbox"
                        checked={filters.topRated}
                        onChange={(e) => onChange({ min_rating: e.target.checked ? '4' : null })}
                        className="w-5 h-5 rounded border-neutral-300 text-primary-600 focus:ring-primary-500"
                    />
                    4 stars and up
                </label>
            </div>
            {listed.length > 0 && (
                <fieldset className="p-5 border-b border-neutral-100">
                    <legend className="text-xs font-bold uppercase tracking-wider text-neutral-500 mb-3">Brand</legend>
                    <div className="space-y-3 max-h-48 overflow-y-auto pr-2">
                        {listed.map((brand) => (
                            <label key={brand.value} className="flex items-center gap-3 cursor-pointer text-sm font-medium text-neutral-700">
                                <input
                                    type="checkbox"
                                    checked={isPicked(brand)}
                                    onChange={() => toggleBrand(brand)}
                                    className="w-5 h-5 rounded border-neutral-300 text-primary-600 focus:ring-primary-500"
                                />
                                <span className="flex-1">{brand.value}</span>
                                <span className="text-xs text-neutral-400">{brand.count}</span>
                            </label>
                        ))}
                    </div>
                </fieldset>
            )}
        </>
    );
}
