import { useState } from 'react';
import { useMutation, useQuery } from '@tanstack/react-query';
import { toast } from 'react-toastify/unstyled';
import Button from '../../ui/Button';
import Modal from '../../ui/Modal';
import { productFieldsApi, type AdminProductField, type LinkingResult, type SpecName } from '../../../api/productFields';
import { emptyField, fieldPayload, type ProductFieldForm } from '../../../lib/productFields';
import { apiErrorMessages } from '../../../utils/apiError';
import FieldSettings from './FieldSettings';

interface Props {
    fields: AdminProductField[];
    categories: { id: number; name: string; parent_id?: number | null }[];
    onLinked: () => void;
}

const count = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;

/** The names ordinary specifications use, each with a way to make its values a field's. */
export default function OtherSpecs({ fields, categories, onLinked }: Props) {
    // Under the fields' key, so saving or deleting a field refreshes this list too.
    const { data: names = [] } = useQuery({
        queryKey: ['admin', 'product-fields', 'other-specs'],
        queryFn: () => productFieldsApi.otherSpecs(),
        meta: { errorMessage: 'Failed to load other specifications' },
    });
    // The name being turned into field values, the new field's settings, and what would happen.
    const [picked, setPicked] = useState<SpecName | null>(null);
    const [form, setForm] = useState<ProductFieldForm>(emptyField());
    const [addValues, setAddValues] = useState(false);
    const [result, setResult] = useState<LinkingResult | null>(null);

    const existing = picked?.field_id ? fields.find((field) => field.id === picked.field_id) : undefined;

    const link = useMutation({
        mutationFn: ({ name, preview, add }: { name: SpecName; preview: boolean; add: boolean }) =>
            productFieldsApi.fromSpec(name.name, name.field_id ? { add_values_as_choices: add } : fieldPayload({ ...form, label: name.name }), preview),
        onSuccess: (done, { preview }) => {
            if (preview) return setResult(done);
            toast.success(`${count(done.linked_count, 'value')} added to ${done.field.label}`);
            setPicked(null);
            onLinked();
        },
        onError: (error: unknown) => apiErrorMessages(error, "Couldn't make the field").forEach((message) => toast.error(message)),
    });

    const start = (name: SpecName) => {
        setPicked(name);
        setForm(emptyField());
        setAddValues(false);
        setResult(null);
        // Joining a field that exists has nothing to choose first.
        if (name.field_id) link.mutate({ name, preview: true, add: false });
    };

    const change = (changes: Partial<ProductFieldForm>) => {
        setForm((current) => ({ ...current, ...changes }));
        setResult(null);
    };

    if (names.length === 0) return null;

    const title = !picked ? '' : existing ? `Add “${picked.name}” to ${existing.label}` : `Make “${picked.name}” a field`;

    return (
        <section className="bg-white rounded-2xl shadow-xs border border-neutral-200/80 overflow-hidden">
            <div className="p-6 sm:px-8 border-b border-neutral-100">
                <h2 className="text-lg font-bold text-neutral-900">Other specs in use</h2>
                <p className="text-sm text-neutral-500 mt-1">Specifications typed on products that aren't a field's value.</p>
            </div>
            <ul className="divide-y divide-neutral-100" aria-label="Other specs in use">
                {names.map((name) => (
                    <li key={name.name} className="p-4 sm:px-8 flex items-center justify-between gap-3">
                        <div>
                            <p className="font-semibold text-neutral-900">{name.name}</p>
                            <p className="text-sm text-neutral-500">{count(name.products_count, 'product')}</p>
                        </div>
                        <Button variant="outline" size="sm" onClick={() => start(name)} aria-label={`${name.field_id ? 'Add to field' : 'Make this a field'}: ${name.name}`}>
                            {name.field_id ? 'Add to field' : 'Make this a field'}
                        </Button>
                    </li>
                ))}
            </ul>

            <Modal isOpen={Boolean(picked)} onClose={() => setPicked(null)} title={title} size="lg">
                {picked && (
                    <form
                        className="space-y-4"
                        onSubmit={(e) => {
                            e.preventDefault();
                            link.mutate({ name: picked, preview: !result, add: addValues });
                        }}
                    >
                        {!picked.field_id && <FieldSettings form={form} change={change} categories={categories} choicesLabel="More choices (the values in use are added)" />}
                        {!picked.field_id && !form.all_products && form.category_ids.length === 0 && (
                            <p className="text-sm text-amber-700">Not offered anywhere yet: the values will show as “Not used by this category” on products.</p>
                        )}
                        {existing?.kind === 'pick_list' && (
                            <label className="flex items-center gap-2 text-sm text-neutral-700">
                                <input
                                    type="checkbox"
                                    checked={addValues}
                                    onChange={(e) => {
                                        setAddValues(e.target.checked);
                                        link.mutate({ name: picked, preview: true, add: e.target.checked });
                                    }}
                                />
                                Add their values as choices
                            </label>
                        )}
                        {result && (
                            <div className="rounded-lg bg-neutral-50 p-3 text-sm text-neutral-700">
                                <p>{count(result.linked_count, 'value')} will become {result.field.label}.</p>
                                {result.unlinked_count > 0 && (
                                    <>
                                        <p className="mt-2">{count(result.unlinked_count, 'value stays', 'values stay')} as other specs:</p>
                                        <ul className="mt-1 max-h-40 overflow-y-auto list-disc pl-5">
                                            {result.unlinked.map((left, index) => (
                                                <li key={`${left.product_id}-${index}`}>{left.product_name}: {left.value} ({left.reason})</li>
                                            ))}
                                        </ul>
                                    </>
                                )}
                            </div>
                        )}
                        <div className="flex justify-end gap-2">
                            <Button variant="ghost" onClick={() => setPicked(null)}>Cancel</Button>
                            <Button type="submit" isLoading={link.isPending}>{!result ? 'Preview' : existing ? 'Add values' : 'Make field'}</Button>
                        </div>
                    </form>
                )}
            </Modal>
        </section>
    );
}
