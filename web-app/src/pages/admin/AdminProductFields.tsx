import { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { ArrowDown, ArrowUp, Pencil, Plus, Trash2 } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../../components/ui/Button';
import ConfirmDialog from '../../components/ui/ConfirmDialog';
import Modal from '../../components/ui/Modal';
import FieldSettings from '../../components/admin/productFields/FieldSettings';
import OtherSpecs from '../../components/admin/productFields/OtherSpecs';
import { productFieldsApi, type AdminProductField } from '../../api/productFields';
import { useAllCategories } from '../../hooks/useCategory';
import { emptyField, fieldPayload, KIND_LABELS, missingChoices, moved, type ProductFieldForm } from '../../lib/productFields';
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
    // Values products hold that a refused pick list lacks, to offer adding them.
    const [lacking, setLacking] = useState<string[]>([]);
    const open = (next: typeof editing) => {
        setLacking([]);
        setEditing(next);
    };

    const refresh = () => queryClient.invalidateQueries({ queryKey: QUERY_KEY });
    const failed = (fallback: string) => (error: unknown) => apiErrorMessages(error, fallback).forEach((message) => toast.error(message));

    const save = useMutation({
        mutationFn: async ({ field, form, addValues }: { field: AdminProductField | null; form: ProductFieldForm; addValues?: boolean }) => {
            const payload = { ...fieldPayload(form), ...(addValues ? { add_values_as_choices: true } : {}) };
            return field ? productFieldsApi.update(field.id, payload) : productFieldsApi.create(payload);
        },
        onSuccess: async () => {
            await refresh();
            open(null);
            toast.success('Field saved');
        },
        onError: (error: unknown) => {
            setLacking(missingChoices(error));
            failed("Couldn't save the field")(error);
        },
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
                <Button onClick={() => open({ field: null, form: emptyField() })} leftIcon={<Plus className="w-4 h-4" />}>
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
                                    <Button variant="ghost" size="sm" aria-label={`Edit ${field.label}`} onClick={() => open({ field, form: formOf(field) })}>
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

            <OtherSpecs fields={fields ?? []} categories={categories} onLinked={refresh} />

            <Modal isOpen={Boolean(editing)} onClose={() => open(null)} title={editing?.field ? 'Edit field' : 'Add field'} size="lg">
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
                        <FieldSettings form={form} change={change} categories={categories} />
                        {lacking.length > 0 && editing.field && (
                            <div className="rounded-lg bg-amber-50 p-3 text-sm text-amber-800">
                                <p>Products have values that aren't choices: {lacking.join(', ')}.</p>
                                <Button variant="outline" size="sm" className="mt-2" onClick={() => save.mutate({ ...editing, addValues: true })}>
                                    Add these values as choices
                                </Button>
                            </div>
                        )}
                        <div className="flex justify-end gap-2">
                            <Button variant="ghost" onClick={() => open(null)}>Cancel</Button>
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
