import { useId, useMemo, useState } from 'react';
import { keepPreviousData, useQuery } from '@tanstack/react-query';
import { useDebouncedValue } from '../../hooks/useDebouncedValue';
import { ArrowDown, ArrowUp, Plus, Search, X } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../ui/Button';
import Input from '../ui/Input';
import { formatPaise } from '../../lib/money';
import { pricesInPaise } from '../../lib/seo';
import {
    adminContentApi,
    AdminCollection,
    CollectionKind,
    CollectionRules,
    CollectionSortOrder,
} from '../../api/content';
import type { Category } from '../../api/category';
import type { Product } from '../../types/product';
import { productService } from '../../services/productService';
import { productFieldsApi } from '../../api/productFields';
import { apiErrorMessage } from '../../utils/apiError';
import { firstImage, thumbnailUrl } from '../../utils/images';

interface CollectionEditorProps {
    collection: AdminCollection | null;
    categories: Category[];
    sortOrders: Record<CollectionSortOrder, string>;
    onSaved: (collection: AdminCollection) => void;
    onCancel: () => void;
}

// Lowest variant price in paise, or null when no variant has one.
const lowestPrice = (product: Product) => {
    const prices = pricesInPaise(product.variants ?? []);
    return prices.length ? Math.min(...prices) : null;
};

function ProductLine({ product, children }: { product: Product; children?: React.ReactNode }) {
    const price = lowestPrice(product);
    const thumb = thumbnailUrl(firstImage(product.images)) ?? product.image_url;
    return (
        <li className="flex items-center gap-3 py-2">
            <div className="w-10 h-10 shrink-0 rounded-lg bg-neutral-100 overflow-hidden">
                {thumb && <img src={thumb} alt="" loading="lazy" className="w-full h-full object-cover" />}
            </div>
            <div className="min-w-0 flex-1">
                <p className="text-sm font-medium text-neutral-900 truncate">{product.name}</p>
                <p className="text-xs text-neutral-500">
                    {price !== null ? formatPaise(price) : 'No price'}
                    {product.status !== 'active' && <span className="ml-2 text-amber-700">Hidden from shoppers ({product.status})</span>}
                </p>
            </div>
            {children}
        </li>
    );
}

/** Create or edit a collection: details, and either hand-picked products or rules. */
export default function CollectionEditor({ collection, categories, sortOrders, onSaved, onCancel }: CollectionEditorProps) {
    const [name, setName] = useState(collection?.name ?? '');
    const [description, setDescription] = useState(collection?.description ?? '');
    const [isActive, setIsActive] = useState(collection?.is_active ?? true);
    const [kind, setKind] = useState<CollectionKind>(collection?.kind ?? 'manual');
    // Hand-picked collections can keep their order; automatic ones need a real sort.
    const [sortOrder, setSortOrder] = useState<CollectionSortOrder>(
        collection?.kind === 'automatic' && collection.sort_order === 'manual' ? 'newest' : collection?.sort_order ?? 'manual');
    const chooseKind = (next: CollectionKind) => {
        setKind(next);
        if (next === 'automatic' && sortOrder === 'manual') setSortOrder('newest');
    };
    const [rules, setRules] = useState<CollectionRules>(collection?.rules ?? {});
    const [picked, setPicked] = useState<Product[]>(collection?.kind === 'manual' ? collection.products ?? [] : []);
    const [image, setImage] = useState<File | null>(null);
    const [removeImage, setRemoveImage] = useState(false);
    const [saving, setSaving] = useState(false);

    const [search, setSearch] = useState('');
    // Product search for the picker, debounced.
    const pickerSearch = useDebouncedValue(kind === 'manual' && search.trim().length >= 2 ? search.trim() : '');
    const { data: found = [] } = useQuery({
        queryKey: ['admin', 'collection-picker', pickerSearch],
        queryFn: async () => {
            try {
                const res = await productService.getProducts({ search: pickerSearch, per_page: 8, status: 'all' });
                return (res.data?.data ?? []) as Product[];
            } catch {
                return [];
            }
        },
        enabled: pickerSearch !== '',
    });
    const results = kind === 'manual' && search.trim().length >= 2 && pickerSearch ? found : [];

    // What the rules match, refreshed as they change.
    const hasRules = useMemo(() => Object.values(rules).some((v) => (Array.isArray(v) ? v.length > 0 : v !== undefined && v !== '' && v !== false)), [rules]);
    const previewing = kind === 'automatic' && hasRules;
    const previewKey = useDebouncedValue(JSON.stringify({ rules, sort: sortOrder === 'manual' ? 'newest' : sortOrder }), 400);
    const previewQuery = useQuery({
        queryKey: ['admin', 'collection-preview', previewKey],
        queryFn: () => {
            const asked = JSON.parse(previewKey) as { rules: CollectionRules; sort: CollectionSortOrder };
            return adminContentApi.previewCollection(asked.rules, asked.sort);
        },
        enabled: previewing,
        placeholderData: keepPreviousData,
    });
    const preview = previewing && !previewQuery.isError ? previewQuery.data ?? null : null;
    const previewError = previewing && previewQuery.isError ? apiErrorMessage(previewQuery.error, "Couldn't check these rules") : null;

    // Suggestions for the attribute boxes, which stay free text: any specification's name works.
    const suggestions = useId();
    const { data: fields = [] } = useQuery({ queryKey: ['admin', 'product-fields'], queryFn: productFieldsApi.list, enabled: kind === 'automatic' });
    const ruleField = fields.find((field) => field.label.toLowerCase() === (rules.attribute_key ?? '').trim().toLowerCase());

    const setRule = <K extends keyof CollectionRules>(key: K, value: CollectionRules[K]) =>
        setRules((current) => ({ ...current, [key]: value }));

    const toggleCategory = (id: number) => {
        const ids = rules.category_ids ?? [];
        setRule('category_ids', ids.includes(id) ? ids.filter((x) => x !== id) : [...ids, id]);
    };

    const move = (index: number, step: number) => {
        setPicked((list) => {
            const next = [...list];
            const [item] = next.splice(index, 1);
            next.splice(index + step, 0, item);
            return next;
        });
    };

    const handleSave = async () => {
        if (!name.trim()) {
            toast.error('Give the collection a name');
            return;
        }
        setSaving(true);
        try {
            const saved = await adminContentApi.saveCollection(collection?.id ?? null, {
                name: name.trim(),
                description: description.trim(),
                kind,
                sort_order: sortOrder,
                is_active: isActive,
                rules: kind === 'automatic' ? rules : {},
                product_ids: kind === 'manual' ? picked.map((p) => Number(p.id)) : undefined,
                image: image ?? undefined,
                remove_image: removeImage && !image ? true : undefined,
            });
            toast.success(collection ? 'Collection saved' : 'Collection created');
            onSaved(saved);
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't save the collection"));
        } finally {
            setSaving(false);
        }
    };

    const pickedIds = new Set(picked.map((p) => String(p.id)));
    const topCategories = categories.filter((c) => !c.parent_id);

    return (
        <div className="space-y-6">
            <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                <Input label="Name" required value={name} onChange={(e) => setName(e.target.value)} placeholder="Summer sale" maxLength={80} />
                <div className="space-y-1.5">
                    <label htmlFor="collection-sort" className="block text-sm font-medium text-neutral-700">Sort products by</label>
                    <select id="collection-sort" value={sortOrder} onChange={(e) => setSortOrder(e.target.value as CollectionSortOrder)}
                        className="w-full rounded-lg border border-neutral-300 bg-white px-3 py-2.5 text-sm">
                        {Object.entries(sortOrders)
                            .filter(([value]) => kind === 'manual' || value !== 'manual')
                            .map(([value, label]) => <option key={value} value={value}>{label}</option>)}
                    </select>
                </div>
                <div className="md:col-span-2 space-y-1.5">
                    <label htmlFor="collection-description" className="block text-sm font-medium text-neutral-700">Description (optional)</label>
                    <textarea id="collection-description" value={description} onChange={(e) => setDescription(e.target.value)} rows={2} maxLength={1000}
                        className="w-full rounded-lg border border-neutral-300 px-3 py-2 text-sm" placeholder="Shown at the top of the collection page" />
                </div>
                <div className="space-y-1.5">
                    <label htmlFor="collection-image" className="block text-sm font-medium text-neutral-700">Header image (optional)</label>
                    <input id="collection-image" type="file" accept="image/png,image/jpeg,image/webp,image/gif,image/avif"
                        onChange={(e) => { setImage(e.target.files?.[0] ?? null); setRemoveImage(false); }} className="block w-full text-sm" />
                    {collection?.image && !image && (
                        <label className="flex items-center gap-2 text-xs text-neutral-600">
                            <input type="checkbox" checked={removeImage} onChange={(e) => setRemoveImage(e.target.checked)} />
                            Remove the current image
                        </label>
                    )}
                </div>
                <label className="flex items-center gap-2 text-sm text-neutral-800 self-end pb-2">
                    <input type="checkbox" checked={isActive} onChange={(e) => setIsActive(e.target.checked)} />
                    Visible to shoppers
                </label>
            </div>

            <fieldset className="space-y-2">
                <legend className="text-sm font-medium text-neutral-700 mb-1">How products get in</legend>
                <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                    {([
                        ['manual', 'Hand-picked', 'You choose the products and their order.'],
                        ['automatic', 'Automatic', 'Every active product that matches your rules, kept up to date.'],
                    ] as const).map(([value, label, help]) => (
                        <label key={value} className={`rounded-xl border p-3 cursor-pointer ${kind === value ? 'border-primary-500 bg-primary-50' : 'border-neutral-200'}`}>
                            <input type="radio" name="collection-kind" value={value} checked={kind === value} onChange={() => chooseKind(value)} className="mr-2" />
                            <span className="text-sm font-semibold">{label}</span>
                            <p className="text-xs text-neutral-500 mt-1 ml-5">{help}</p>
                        </label>
                    ))}
                </div>
            </fieldset>

            {kind === 'manual' ? (
                <div className="space-y-3">
                    <div className="relative">
                        <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-neutral-400" />
                        <input value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Search products to add…"
                            aria-label="Search products to add" className="w-full rounded-lg border border-neutral-300 pl-9 pr-3 py-2.5 text-sm" />
                    </div>
                    {results.length > 0 && (
                        <ul className="divide-y divide-neutral-100 rounded-lg border border-neutral-200 px-3 max-h-64 overflow-y-auto">
                            {results.map((product) => (
                                <ProductLine key={product.id} product={product}>
                                    <Button size="sm" variant="outline" disabled={pickedIds.has(String(product.id))}
                                        onClick={() => setPicked((list) => [...list, product])} leftIcon={<Plus className="w-3.5 h-3.5" />}>
                                        {pickedIds.has(String(product.id)) ? 'Added' : 'Add'}
                                    </Button>
                                </ProductLine>
                            ))}
                        </ul>
                    )}
                    <div>
                        <p className="text-sm font-medium text-neutral-700">{picked.length} {picked.length === 1 ? 'product' : 'products'} in this collection</p>
                        {picked.length === 0 ? (
                            <p className="text-sm text-neutral-500 mt-1">Search above to add products.</p>
                        ) : (
                            <ol className="divide-y divide-neutral-100 rounded-lg border border-neutral-200 px-3 mt-2">
                                {picked.map((product, index) => (
                                    <ProductLine key={product.id} product={product}>
                                        <div className="flex gap-1">
                                            <button type="button" aria-label={`Move ${product.name} up`} disabled={index === 0} onClick={() => move(index, -1)} className="p-1.5 rounded hover:bg-neutral-100 disabled:opacity-30"><ArrowUp className="w-4 h-4" /></button>
                                            <button type="button" aria-label={`Move ${product.name} down`} disabled={index === picked.length - 1} onClick={() => move(index, 1)} className="p-1.5 rounded hover:bg-neutral-100 disabled:opacity-30"><ArrowDown className="w-4 h-4" /></button>
                                            <button type="button" aria-label={`Remove ${product.name}`} onClick={() => setPicked((list) => list.filter((_, i) => i !== index))} className="p-1.5 rounded hover:bg-red-50 text-red-600"><X className="w-4 h-4" /></button>
                                        </div>
                                    </ProductLine>
                                ))}
                            </ol>
                        )}
                    </div>
                </div>
            ) : (
                <div className="space-y-4">
                    <p className="text-sm text-neutral-600">Products must match every rule you set.</p>
                    <fieldset>
                        <legend className="text-sm font-medium text-neutral-700 mb-2">In these categories (and their subcategories)</legend>
                        {topCategories.length === 0 ? (
                            <p className="text-sm text-neutral-500">No categories yet.</p>
                        ) : (
                            <div className="flex flex-wrap gap-2">
                                {topCategories.map((category) => {
                                    const on = (rules.category_ids ?? []).includes(category.id);
                                    return (
                                        <button key={category.id} type="button" aria-pressed={on} onClick={() => toggleCategory(category.id)}
                                            className={`px-3 py-1.5 rounded-full text-sm border ${on ? 'bg-primary-600 text-white border-primary-600' : 'bg-white text-neutral-700 border-neutral-300'}`}>
                                            {category.name}
                                        </button>
                                    );
                                })}
                            </div>
                        )}
                    </fieldset>
                    <div className="grid grid-cols-2 md:grid-cols-4 gap-4">
                        <Input label="Price from (₹)" type="number" min={0} value={rules.min_price ?? ''} onChange={(e) => setRule('min_price', e.target.value || undefined)} />
                        <Input label="Price up to (₹)" type="number" min={0} value={rules.max_price ?? ''} onChange={(e) => setRule('max_price', e.target.value || undefined)} />
                        <Input label="Attribute name" list={`${suggestions}-names`} value={rules.attribute_key ?? ''} onChange={(e) => setRule('attribute_key', e.target.value || undefined)} placeholder="Warranty" />
                        <Input label="Attribute value" list={`${suggestions}-values`} value={rules.attribute_value ?? ''} onChange={(e) => setRule('attribute_value', e.target.value || undefined)} placeholder="1 year" />
                        <datalist id={`${suggestions}-names`}>{fields.map((field) => <option key={field.id} value={field.label} />)}</datalist>
                        <datalist id={`${suggestions}-values`}>{ruleField?.choices.map((choice) => <option key={choice} value={choice} />)}</datalist>
                        <Input label="Added in the last (days)" type="number" min={1} max={365} value={rules.added_within_days ?? ''}
                            onChange={(e) => setRule('added_within_days', e.target.value ? Number(e.target.value) : undefined)} />
                        <label className="flex items-center gap-2 text-sm text-neutral-800 self-end pb-2 col-span-2">
                            <input type="checkbox" checked={!!rules.in_stock_only} onChange={(e) => setRule('in_stock_only', e.target.checked || undefined)} />
                            Only products in stock
                        </label>
                    </div>
                    <div className="rounded-xl bg-neutral-50 border border-neutral-200 p-3" aria-live="polite">
                        {!hasRules ? (
                            <p className="text-sm text-neutral-500">Set at least one rule to see which products match.</p>
                        ) : previewError ? (
                            <p className="text-sm text-red-700">{previewError}</p>
                        ) : preview ? (
                            <>
                                <p className="text-sm font-medium text-neutral-800">Matches {preview.count} active {preview.count === 1 ? 'product' : 'products'} right now</p>
                                {preview.products.length > 0 && (
                                    <ul className="divide-y divide-neutral-100 mt-1">
                                        {preview.products.slice(0, 5).map((product) => <ProductLine key={product.id} product={product} />)}
                                    </ul>
                                )}
                            </>
                        ) : (
                            <p className="text-sm text-neutral-500">Checking…</p>
                        )}
                    </div>
                </div>
            )}

            <div className="flex justify-end gap-3 pt-2 border-t border-neutral-100">
                <Button variant="outline" onClick={onCancel} disabled={saving}>Cancel</Button>
                <Button onClick={handleSave} isLoading={saving} disabled={saving}>{collection ? 'Save collection' : 'Create collection'}</Button>
            </div>
        </div>
    );
}
