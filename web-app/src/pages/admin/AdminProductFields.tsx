import { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { ArrowDown, ArrowUp, Pencil, Plus, Trash2 } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../../components/ui/Button';
import ConfirmDialog from '../../components/ui/ConfirmDialog';
import Modal from '../../components/ui/Modal';
import { productFieldsApi, type AdminProductField, type ProductFieldKind } from '../../api/productFields';
import { useAllCategories } from '../../hooks/useCategory';
import { categoryNames, emptyField, fieldPayload, KIND_LABELS, moved, type ProductFieldForm } from '../../lib/productFields';
import { apiErrorMessages } from '../../utils/apiError';

const QUERY_KEY = ['admin', 'product-fields'];
const inputClass = 'mt-1 w-full rounded-lg border border-neutral-300 bg-white px-3 py-2 text-sm';

const formOf = (field: AdminProductField): ProductFieldForm => ({
    label: field.label,
    kind: field.kind,
    choices: field.choices.join('\n'),
    unit: field.unit ?? '',
    filterable: field.filterable,
    all_products: field.all_products,
    category_ids: field.category_ids,
});

const count = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;

const offeredOn = (field: AdminProductField) =>
    field.all_products ? 'All products' : field.category_ids.length ? count(field.category_ids.length, 'category', 'categories') : 'No category yet';

/** The store's own product fields (Admin › Product fields): what products can say, and where. */
export default function AdminProductFields() {
    const queryClient = useQueryClient();
    const { data: fields, isPending } = useQuery({
        queryKey: QUERY_KEY,
        queryFn: () => productFieldsApi.list(),
        meta: { errorMessage: 'Failed to load product fields' },
    });
    const { data: categories = [] } = useAllCategories();
    // The field being edited (null: a new one), and what its form holds.
    const [editing, setEditing] = useState<{ field: AdminProductField | null; form: ProductFieldForm } | null>(null);
    const [deleting, setDeleting] = useState<AdminProductField | null>(null);

    const refresh = () => queryClient.invalidateQueries({ queryKey: QUERY_KEY });
    const failed = (fallback: string) => (error: unknown) => apiErrorMessages(error, fallback).forEach((message) => toast.error(message));

    const save = useMutation({
        mutationFn: async ({ field, form }: { field: AdminProductField | null; form: ProductFieldForm }) =>
            field ? productFieldsApi.update(field.id, fieldPayload(form)) : productFieldsApi.create(fieldPayload(form)),
        onSuccess: async () => {
            await refresh();
            setEditing(null);
            toast.success('Field saved');
        },
        onError: failed("Couldn't save the field"),
    });
    const reorder = useMutation({
        mutationFn: (ids: number[]) => productFieldsApi.reorder(ids),
        onSuccess: refresh,
        onError: failed("Couldn't reorder the fields"),
    });
    const remove = useMutation({
        mutationFn: (id: number) => productFieldsApi.remove(id),
        onSuccess: async () => {
            await refresh();
            setDeleting(null);
            toast.success('Field deleted');
        },
        onError: failed("Couldn't delete the field"),
    });

    const change = (changes: Partial<ProductFieldForm>) => setEditing((current) => current && { ...current, form: { ...current.form, ...changes } });
    const form = editing?.form;

    return (
        <div className="space-y-6">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
                <div>
                    <h1 className="text-3xl font-display font-bold text-neutral-900 tracking-tight">Product fields</h1>
                    <p className="text-sm text-neutral-500 mt-1">The details your products can have, such as size, material or warranty.</p>
                </div>
                <Button onClick={() => setEditing({ field: null, form: emptyField() })} leftIcon={<Plus className="w-4 h-4" />}>
                    Add field
                </Button>
            </div>

            <section className="bg-white rounded-2xl shadow-xs border border-neutral-200/80 overflow-hidden">
                {isPending ? (
                    <p className="p-6 sm:px-8 text-sm text-neutral-500">Loading…</p>
                ) : !fields?.length ? (
                    <p className="p-6 sm:px-8 text-sm text-neutral-500">No fields yet.</p>
                ) : (
                    <ul className="divide-y divide-neutral-100" aria-label="Product fields">
                        {fields.map((field, index) => (
                            <li key={field.id} className="p-4 sm:px-8 flex flex-col sm:flex-row sm:items-center justify-between gap-3">
                                <div className="min-w-0">
                                    <p className="font-semibold text-neutral-900">{field.label}</p>
                                    <p className="text-sm text-neutral-500">
                                        {[
                                            KIND_LABELS[field.kind] + (field.unit ? ` (${field.unit})` : ''),
                                            offeredOn(field),
                                            count(field.products_count, 'product'),
                                            field.filterable && 'Shopper filter',
                                        ].filter(Boolean).join(' · ')}
                                    </p>
                                </div>
                                <div className="flex gap-1">
                                    <Button variant="ghost" size="sm" aria-label={`Move ${field.label} up`} disabled={index === 0 || reorder.isPending}
                                        onClick={() => reorder.mutate(moved(fields, index, -1).map((each) => each.id))}>
                                        <ArrowUp className="w-4 h-4" />
                                    </Button>
                                    <Button variant="ghost" size="sm" aria-label={`Move ${field.label} down`} disabled={index === fields.length - 1 || reorder.isPending}
                                        onClick={() => reorder.mutate(moved(fields, index, 1).map((each) => each.id))}>
                                        <ArrowDown className="w-4 h-4" />
                                    </Button>
                                    <Button variant="ghost" size="sm" aria-label={`Edit ${field.label}`} onClick={() => setEditing({ field, form: formOf(field) })}>
                                        <Pencil className="w-4 h-4" />
                                    </Button>
                                    <Button variant="ghost" size="sm" aria-label={`Delete ${field.label}`} onClick={() => setDeleting(field)}>
                                        <Trash2 className="w-4 h-4" />
                                    </Button>
                                </div>
                            </li>
                        ))}
                    </ul>
                )}
            </section>

            <Modal isOpen={Boolean(editing)} onClose={() => setEditing(null)} title={editing?.field ? 'Edit field' : 'Add field'} size="lg">
                {editing && form && (
                    <form
                        className="space-y-4"
                        onSubmit={(e) => {
                            e.preventDefault();
                            save.mutate(editing);
                        }}
                    >
                        <label className="block text-sm font-medium text-neutral-700">
                            Name
                            <input className={inputClass} value={form.label} maxLength={60} required onChange={(e) => change({ label: e.target.value })} />
                        </label>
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
                                    Choices, one per line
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
                                Unit (optional)
                                <input className={inputClass} value={form.unit} maxLength={20} placeholder="mm" onChange={(e) => change({ unit: e.target.value })} />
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
                        <div className="flex justify-end gap-2">
                            <Button variant="ghost" onClick={() => setEditing(null)}>Cancel</Button>
                            <Button type="submit" isLoading={save.isPending}>Save field</Button>
                        </div>
                    </form>
                )}
            </Modal>

            <ConfirmDialog
                isOpen={Boolean(deleting)}
                onClose={() => setDeleting(null)}
                onConfirm={() => deleting && remove.mutate(deleting.id)}
                title="Delete field"
                message={deleting ? `Delete "${deleting.label}"? ${deleting.products_count ? `Its values on ${count(deleting.products_count, 'product')} are kept as other specifications.` : 'No product has a value for it.'}` : ''}
                confirmText="Delete"
                variant="danger"
                isLoading={remove.isPending}
            />
        </div>
    );
}
