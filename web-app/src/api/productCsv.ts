import { apiService, type ApiError } from "./apiService";

/** What an import did, or would do in a preview. Missing counts are zero. */
export interface ProductImportSummary {
    products_created?: number;
    products_updated?: number;
    products_unchanged?: number;
    variants_created?: number;
    variants_updated?: number;
    categories_created?: number;
}

/** A problem with the file: `row` is the spreadsheet row, or null for the whole file. */
export interface ProductImportError {
    row: number | null;
    message: string;
}

export interface ProductImportResult {
    ok: boolean;
    summary: ProductImportSummary;
    /** Every error; `errors` holds the first 100. */
    error_count: number;
    errors: ProductImportError[];
}

// A full file (5,000 rows) can take longer than the client's usual 30 seconds.
const IMPORT_TIMEOUT_MS = 120_000;

/**
 * The product spreadsheet (one row per variant, grouped by handle). Export downloads the whole
 * catalogue; import is sent twice, first as a preview that saves nothing.
 */
export const ProductCsvAPI = {
    async export(): Promise<{ blob: Blob; filename: string }> {
        const res = await apiService.get<Blob>("/admin/product_export", undefined, { responseType: "blob" });
        const disposition = String(res.headers?.["content-disposition"] ?? "");
        const filename = disposition.match(/filename="([^"]+)"/)?.[1] ?? "products.csv";
        if (!res.data) throw new Error("The export came back empty");
        return { blob: res.data, filename };
    },

    async import(file: File, preview: boolean): Promise<ProductImportResult> {
        const data = new FormData();
        data.append("file", file);
        data.append("preview", String(preview));
        try {
            const res = await apiService.post<ProductImportResult>("/admin/product_import", data, { timeout: IMPORT_TIMEOUT_MS });
            if (!res.data) throw new Error("The import came back empty");
            return res.data;
        } catch (err) {
            // An import that finds errors is refused (422) with the same report as a preview.
            const body = (err as ApiError)?.error as { data?: ProductImportResult } | undefined;
            if (body?.data?.errors) return body.data;
            throw err;
        }
    },
};
