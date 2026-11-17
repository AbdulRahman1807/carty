/**
 * Builds a multipart form the way Rails reads nested params:
 * `banner[title]`, `collection[rules][min_price]`, `collection[rules][category_ids][]`.
 * Files are sent as files, null as an empty value (Rails turns it into nil), undefined is skipped.
 */
export const toRailsFormData = (root: string, values: Record<string, unknown>): FormData => {
    const form = new FormData();
    const append = (key: string, value: unknown) => {
        if (value === undefined) return;
        if (typeof File !== 'undefined' && value instanceof File) form.append(key, value);
        else if (Array.isArray(value)) value.forEach((item) => append(`${key}[]`, item));
        else if (value !== null && typeof value === 'object') Object.entries(value).forEach(([k, v]) => append(`${key}[${k}]`, v));
        else form.append(key, value === null ? '' : String(value));
    };
    Object.entries(values).forEach(([key, value]) => append(`${root}[${key}]`, value));
    return form;
};
