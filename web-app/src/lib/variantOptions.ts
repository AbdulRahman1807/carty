// The product form's options (Size, Colour) and the variants made from their values. Nothing
// about them is stored but the option names: a variant's values are its name ("S / Black").
import type { Variant } from '../components/products/productForm';
import { OPTION_SEPARATOR, optionValues } from './productVariants';

const tidy = (text: string) => text.trim().replace(/\s+/g, ' ');
const same = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();
const unnamed = (name = '') => name.trim() === '' || same(name.trim(), 'default');
/** The option values a variant's name holds; an unnamed or default variant has none. */
export const valuesOf = (name?: string): string[] => (unnamed(name) ? [] : optionValues(name));
const join = (values: string[]) => values.join(OPTION_SEPARATOR);
const live = (variants: Variant[]) => variants.filter((variant) => !variant._destroy);

/** How many options are named: the second counts only after the first. */
export const optionCount = (names: string[] = []): number => (names[0]?.trim() ? (names[1]?.trim() ? 2 : 1) : 0);

/** Whether a variant's name is one value for each named option. */
export function fitsOptions(name: string | undefined, names: string[]): boolean {
    const values = valuesOf(name);
    return values.length > 0 && values.length === optionCount(names) && values.every(Boolean);
}

// A name with fewer values than there are options is waiting for the next one.
function valuesAt(variants: Variant[], count: number, slot: number): string[] {
    const found: string[] = [];
    for (const variant of live(variants)) {
        const values = valuesOf(variant.name);
        if (values.length > count || !values[slot]) continue;
        if (!found.some((value) => same(value, values[slot]))) found.push(values[slot]);
    }
    return found;
}

export interface Option {
    slot: number;
    name: string;
    values: string[];
}

export const optionList = (variants: Variant[], names: string[]): Option[] =>
    Array.from({ length: optionCount(names) }, (_, slot) => ({ slot, name: names[slot], values: valuesAt(variants, optionCount(names), slot) }));

/** Whether the form asks for a variant's name: options write it themselves, and a lone new one needs none. */
export function asksForName(variant: Variant, names: string[], shown: number): boolean {
    const count = optionCount(names);
    if (count > 0) return valuesOf(variant.name).length > count;
    return Boolean(variant.id) || shown > 1;
}

/** Why a value can't be added to an option, or null. */
export function valueProblem(values: string[], value: string): string | null {
    const text = tidy(value);
    if (` ${text} `.includes(OPTION_SEPARATOR)) return `A value can’t contain "${OPTION_SEPARATOR}"`;
    return values.some((each) => same(each, text)) ? `${text} is already listed` : null;
}

/** The variants with one of this name: a removed one comes back, an unnamed one takes the name. */
export function addCombination(variants: Variant[], name: string): Variant[] {
    if (live(variants).some((variant) => same(variant.name ?? '', name))) return variants;

    const removed = variants.findIndex((variant) => variant._destroy && same(variant.name ?? '', name));
    if (removed >= 0) return variants.map((variant, i) => (i === removed ? { ...variant, _destroy: false } : variant));

    const blank = variants.findIndex((variant) => !variant._destroy && unnamed(variant.name));
    if (blank >= 0) return variants.map((variant, i) => (i === blank ? { ...variant, name } : variant));

    const first = live(variants)[0];
    return [...variants, { name, price: first?.price ?? '', mrp: first?.mrp ?? '', sku: '', stock: '' }];
}

/** The variants once an option (at slot, of count) has this value too. */
export function addValue(variants: Variant[], count: number, slot: number, value: string): Variant[] {
    const text = tidy(value);
    if (!text || valueProblem(valuesAt(variants, count, slot), text)) return variants;
    if (count === 1) return addCombination(variants, text);

    // The second option's first value goes on every variant: none is added. It can't come first.
    if (slot === 1 && valuesAt(variants, count, 1).length === 0) {
        return variants.map((variant) => (!variant._destroy && valuesOf(variant.name).length === 1
            ? { ...variant, name: join([valuesOf(variant.name)[0], text]) }
            : variant));
    }
    const others = valuesAt(variants, count, 1 - slot);
    if (others.length === 0) return addCombination(variants, text);
    return others.reduce((list, other) => addCombination(list, join(slot === 0 ? [text, other] : [other, text])), variants);
}

/** The same variants with a value spelled differently. */
export function renameValue(variants: Variant[], count: number, slot: number, from: string, to: string): Variant[] {
    const text = tidy(to);
    if (!text) return variants;
    return variants.map((variant) => {
        const values = valuesOf(variant.name);
        if (values.length > count || !values[slot] || !same(values[slot], from)) return variant;
        return { ...variant, name: join(values.map((each, i) => (i === slot ? text : each))) };
    });
}

// The names without what is at slot; a variant left with nothing to be named by is the default.
const withoutSlot = (variants: Variant[], slot: number): Variant[] => variants.map((variant) => {
    const values = valuesOf(variant.name);
    if (variant._destroy || values.length <= slot) return variant;
    return { ...variant, name: join(values.filter((_, i) => i !== slot)) || 'Default' };
});

/** Whether an option's only value can't go: the second option's values would become the first's. */
export const holdsSecondOption = (variants: Variant[], count: number, slot: number): boolean =>
    slot === 0 && valuesAt(variants, count, 0).length === 1 && valuesAt(variants, count, 1).length > 0;

/**
 * The variants without those of a value: saved ones marked for removal, new ones gone. An
 * option's only value just comes off the names, so the variants keep their stock and SKUs.
 */
export function removeValue(variants: Variant[], count: number, slot: number, value: string): Variant[] {
    const values = valuesAt(variants, count, slot);
    if (values.length === 1 && same(values[0], value)) {
        return holdsSecondOption(variants, count, slot) ? variants : withoutSlot(variants, slot);
    }
    const has = (variant: Variant) => {
        const values = valuesOf(variant.name);
        return !variant._destroy && values.length <= count && Boolean(values[slot]) && same(values[slot], value);
    };
    return variants.filter((variant) => !has(variant) || variant.id).map((variant) => (has(variant) ? { ...variant, _destroy: true } : variant));
}

/** Drops an option that has at most one value: the variants stay, without it in their names. */
export function removeOption(names: string[], variants: Variant[], slot: number): { optionNames: string[]; variants: Variant[] } {
    return { optionNames: [names[1 - slot] ?? '', ''], variants: withoutSlot(variants, slot) };
}

/** The pairs of values no variant has, once every name fits: what isn't sold. */
export function missingCombinations(variants: Variant[], names: string[]): string[] {
    if (optionCount(names) !== 2 || !live(variants).every((variant) => fitsOptions(variant.name, names))) return [];
    const sold = new Set(live(variants).map((variant) => join(valuesOf(variant.name)).toLowerCase()));
    const [first, second] = optionList(variants, names).map((option) => option.values);
    return first.flatMap((a) => second.map((b) => join([a, b]))).filter((name) => !sold.has(name.toLowerCase()));
}
