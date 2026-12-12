// How a product's specifications split between the store's fields and the rest, on the admin
// product form and the product page.
import type { ProductField } from '../api/productFields';
import type { ProductAttribute } from '../types/product';

// As the server reads a number: digits with an optional decimal part; the unit is the field's.
const NUMBER_FORMAT = /^-?\d+(\.\d+)?$/;

const tidy = (text: string) => text.trim().replace(/\s+/g, ' ');
const sameName = (a: string, b: string) => tidy(a).toLowerCase() === tidy(b).toLowerCase();

/** The value as the field keeps it, or null when it doesn't fit the field. */
export function storedValue(field: ProductField, value: string): string | null {
    const text = tidy(value);
    if (field.kind === 'pick_list') return field.choices.find((choice) => choice.toLowerCase() === text.toLowerCase()) ?? null;
    if (field.kind === 'number') return NUMBER_FORMAT.test(text) ? text : null;
    return text;
}

const requirement = (field: ProductField) =>
    field.kind === 'pick_list' ? `must be one of: ${field.choices.join(', ')}` : 'must be a number, without the unit';

/**
 * A saved specification named like one of the fields is that field's value, when it fits and the
 * product has none yet. Decided from the product as saved, so a row being typed never jumps.
 */
export function adoptSpecs(attributes: ProductAttribute[], fields: ProductField[], saved: ProductAttribute[]): ProductAttribute[] {
    const adopted = new Map<ProductAttribute['id'], ProductField>();
    for (const field of fields) {
        if (attributes.some((row) => row.product_field_id === field.id)) continue;
        const match = saved.find((row) => row.id && !row.product_field_id && sameName(row.key, field.label) && storedValue(field, row.value));
        if (match) adopted.set(match.id, field);
    }

    return attributes.map((row) => {
        const field = row.id && !row.product_field_id && !row._destroy ? adopted.get(row.id) : undefined;
        // Still so as the row stands: it may have been typed in while the fields were loading.
        const value = field && sameName(row.key, field.label) ? storedValue(field, row.value) : null;
        return field && value !== null ? { ...row, product_field_id: field.id, value } : row;
    });
}

export interface SpecSections {
    /** The category's fields, each with the row holding its value (an index into the list), if any. */
    fields: { field: ProductField; index: number | null }[];
    /** Rows that are no field's value. */
    other: number[];
    /** Values of fields the product's category no longer offers. */
    unused: number[];
    /** Why an "other" row couldn't become the value of the field of its name, by index. */
    hints: Record<number, string>;
}

export function specSections(attributes: ProductAttribute[], fields: ProductField[], saved: ProductAttribute[]): SpecSections {
    const sections: SpecSections = { fields: [], other: [], unused: [], hints: {} };
    const rows = adoptSpecs(attributes, fields, saved);
    const live = rows.map((row, index) => ({ row, index })).filter(({ row }) => !row._destroy);
    const offered = new Set(fields.map((field) => field.id));

    for (const { row, index } of live) {
        if (!row.product_field_id) sections.other.push(index);
        else if (!offered.has(row.product_field_id)) sections.unused.push(index);
    }

    for (const field of fields) {
        const own = live.find(({ row }) => row.product_field_id === field.id);
        // A saved specification of this name that doesn't fit holds the field back: two
        // specifications of one name can't be saved.
        const inTheWay = own ? undefined : live.find(({ row }) => !row.product_field_id && sameName(row.key, field.label)
            && saved.some((each) => each.id === row.id && row.id && sameName(each.key, field.label)));
        if (inTheWay) {
            sections.hints[inTheWay.index] = `${field.label} ${requirement(field)}. Change the ${field.label} field’s choices, or remove this to pick one.`;
        } else {
            sections.fields.push({ field, index: own?.index ?? null });
        }
    }

    return sections;
}

/** The rows with the field's value set as typed; emptied, its row goes (a saved one is marked). */
export function setFieldValue(attributes: ProductAttribute[], field: ProductField, value: string): ProductAttribute[] {
    const index = attributes.findIndex((row) => row.product_field_id === field.id);
    if (index < 0) return value === '' ? attributes : [...attributes, { key: field.label, value, product_field_id: field.id }];

    const row = attributes[index];
    if (value === '' && !row.id) return attributes.filter((_, i) => i !== index);
    return attributes.map((each, i) => (i === index ? { ...row, value, _destroy: value === '' } : each));
}

/** A specification's value as the product page shows it. */
export const specText = (spec: Pick<ProductAttribute, 'value' | 'unit'>): string =>
    spec.unit ? `${spec.value} ${spec.unit}` : spec.value;
