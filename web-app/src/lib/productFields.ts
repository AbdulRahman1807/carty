// The rules of the product field screens (Admin › Product fields and the category editor).
import type { ProductFieldInput, ProductFieldKind } from '../api/productFields';

/** The form as typed: choices are one per line. */
export interface ProductFieldForm {
    label: string;
    kind: ProductFieldKind;
    choices: string;
    unit: string;
    filterable: boolean;
    all_products: boolean;
    category_ids: number[];
}

export const KIND_LABELS: Record<ProductFieldKind, string> = { text: 'Text', pick_list: 'Pick list', number: 'Number' };

export const emptyField = (): ProductFieldForm => ({
    label: '', kind: 'text', choices: '', unit: '', filterable: false, all_products: false, category_ids: [],
});

export const choicesFrom = (text: string): string[] => text.split('\n').map((line) => line.trim()).filter(Boolean);

export const fieldPayload = (form: ProductFieldForm): ProductFieldInput => ({
    label: form.label.trim(),
    kind: form.kind,
    choices: form.kind === 'pick_list' ? choicesFrom(form.choices) : [],
    unit: form.kind === 'number' ? form.unit.trim() : '',
    filterable: form.kind === 'pick_list' && form.filterable,
    all_products: form.all_products,
    category_ids: form.category_ids,
});

/** The list with the entry at index moved one place up (-1) or down (1). */
export const moved = <T,>(list: T[], index: number, by: -1 | 1): T[] => {
    const next = [...list];
    [next[index], next[index + by]] = [next[index + by], next[index]];
    return next;
};

type Node = { id: number; name: string; parent_id?: number | null };

/** Each category as "Parent › Child", in that order. */
export function categoryNames(categories: Node[]): { id: number; name: string }[] {
    const byId = new Map(categories.map((category) => [category.id, category]));
    const path = (category: Node) => {
        const names = [category.name];
        const seen = new Set([category.id]);
        for (let parent = byId.get(category.parent_id ?? 0); parent && !seen.has(parent.id); parent = byId.get(parent.parent_id ?? 0)) {
            names.unshift(parent.name);
            seen.add(parent.id);
        }
        return names.join(' › ');
    };
    return categories.map((category) => ({ id: category.id, name: path(category) })).sort((a, b) => a.name.localeCompare(b.name));
}

/** The values a refused save says a pick list lacks (none for any other failure). */
export function missingChoices(error: unknown): string[] {
    const values = (error as { response?: { data?: { data?: { missing_choices?: unknown } } } } | null)?.response?.data?.data?.missing_choices;
    return Array.isArray(values) ? values.filter((value): value is string => typeof value === 'string') : [];
}
