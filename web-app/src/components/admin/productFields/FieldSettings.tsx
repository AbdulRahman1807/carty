import type { ProductFieldKind } from '../../../api/productFields';
import { categoryNames, KIND_LABELS, type ProductFieldForm } from '../../../lib/productFields';

export const inputClass = 'mt-1 w-full rounded-lg border border-neutral-300 bg-white px-3 py-2 text-sm';

interface Props {
    form: ProductFieldForm;
    change: (changes: Partial<ProductFieldForm>) => void;
    categories: { id: number; name: string; parent_id?: number | null }[];
    /** What the choices box is called, when it isn't the whole list. */
    choicesLabel?: string;
}

/** Everything about a field but its name: its kind, choices, unit and where it's offered. */
export default function FieldSettings({ form, change, categories, choicesLabel = 'Choices, one per line' }: Props) {
    return (
        <>
            <label className="block text-sm font-medium text-neutral-700">
                Kind
                <select className={inputClass} value={form.kind} onChange={(e) => change({ kind: e.target.value as ProductFieldKind })}>
                    {Object.entries(KIND_LABELS).map(([kind, label]) => (
                        <option key={kind} value={kind}>{label}</option>
                    ))}
                </select>
            </label>
            {form.kind === 'pick_list' && (
                <>
                    <label className="block text-sm font-medium text-neutral-700">
                        {choicesLabel}
                        <textarea className={inputClass} rows={5} value={form.choices} onChange={(e) => change({ choices: e.target.value })} />
                    </label>
                    <label className="flex items-center gap-2 text-sm text-neutral-700">
                        <input type="checkbox" checked={form.filterable} onChange={(e) => change({ filterable: e.target.checked })} />
                        Let shoppers filter by it
                    </label>
                </>
            )}
            {form.kind === 'number' && (
                <label className="block text-sm font-medium text-neutral-700">
                    Unit (optional), e.g. mm
                    <input className={inputClass} value={form.unit} maxLength={20} onChange={(e) => change({ unit: e.target.value })} />
                </label>
            )}
            <label className="flex items-center gap-2 text-sm text-neutral-700">
                <input type="checkbox" checked={form.all_products} onChange={(e) => change({ all_products: e.target.checked })} />
                Offer it on all products
            </label>
            <fieldset>
                <legend className="text-sm font-medium text-neutral-700">Categories (their subcategories get it too)</legend>
                <div className="mt-2 max-h-48 overflow-y-auto space-y-1 rounded-lg border border-neutral-200 p-3">
                    {categories.length === 0 && <p className="text-sm text-neutral-500">No categories yet.</p>}
                    {categoryNames(categories).map(({ id, name }) => (
                        <label key={id} className="flex items-center gap-2 text-sm text-neutral-700">
                            <input
                                type="checkbox"
                                checked={form.category_ids.includes(id)}
                                onChange={(e) => change({ category_ids: e.target.checked ? [...form.category_ids, id] : form.category_ids.filter((each) => each !== id) })}
                            />
                            {name}
                        </label>
                    ))}
                </div>
            </fieldset>
        </>
    );
}
