import { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { AlertCircle, CheckCircle } from "lucide-react";
import { toast } from "react-toastify/unstyled";
import Modal from "../ui/Modal";
import Button from "../ui/Button";
import { ProductCsvAPI, type ProductImportResult, type ProductImportSummary } from "../../api/productCsv";
import { apiErrorMessage } from "../../utils/apiError";

interface Props {
    isOpen: boolean;
    onClose: () => void;
    /** Downloads the current catalogue, the file to start from. */
    onExport: () => void;
}

const plural = (count: number, singular: string, pluralForm = `${singular}s`) => `${count} ${count === 1 ? singular : pluralForm}`;

/** "2 new products, 1 updated · 3 new variants · 1 new category", leaving out the zeros. */
function describe(summary: ProductImportSummary): string[] {
    const products = [
        summary.products_created && plural(summary.products_created, "new product"),
        summary.products_updated && `${plural(summary.products_updated, "product")} updated`,
        summary.products_unchanged && `${plural(summary.products_unchanged, "product")} unchanged`,
    ];
    const variants = [
        summary.variants_created && plural(summary.variants_created, "new variant"),
        summary.variants_updated && `${plural(summary.variants_updated, "variant")} updated`,
    ];
    const categories = [summary.categories_created && plural(summary.categories_created, "new category", "new categories")];
    const stock = [summary.stock_ignored && `Stock not changed for ${plural(summary.stock_ignored, "variant")} whose stock in the file differs`];
    return [products, variants, categories, stock].map((parts) => parts.filter(Boolean).join(", ")).filter(Boolean);
}

/**
 * Admin › Products › Import. The file is checked first (a preview that saves nothing); it can
 * be imported only once the check finds no errors, and then all of it is saved or none.
 */
export default function ProductImportModal({ isOpen, onClose, onExport }: Props) {
    const queryClient = useQueryClient();
    const [file, setFile] = useState<File | null>(null);
    const [preview, setPreview] = useState<ProductImportResult | null>(null);
    const [busy, setBusy] = useState<"checking" | "importing" | null>(null);
    const [updateStock, setUpdateStock] = useState(false);

    const close = () => {
        if (busy) return;
        setFile(null);
        setPreview(null);
        setUpdateStock(false);
        onClose();
    };

    // The check is redone after a change, so what is imported is what was checked.
    const chooseUpdateStock = (checked: boolean) => {
        setUpdateStock(checked);
        setPreview(null);
    };

    const chooseFile = (chosen: File | null) => {
        setFile(chosen);
        setPreview(null);
    };

    const check = async () => {
        if (!file) return;
        setBusy("checking");
        try {
            setPreview(await ProductCsvAPI.import(file, true, updateStock));
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "The file couldn't be checked"));
        } finally {
            setBusy(null);
        }
    };

    const runImport = async () => {
        if (!file) return;
        setBusy("importing");
        try {
            const result = await ProductCsvAPI.import(file, false, updateStock);
            if (!result.ok) {
                setPreview(result);
                return;
            }
            await Promise.all([
                queryClient.invalidateQueries({ queryKey: ["products"] }),
                queryClient.invalidateQueries({ queryKey: ["categories"] }),
            ]);
            toast.success(`Imported: ${describe(result.summary).join("; ") || "nothing to change"}`);
            setFile(null);
            setPreview(null);
            setUpdateStock(false);
            onClose();
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "The import failed. Nothing was saved."));
        } finally {
            setBusy(null);
        }
    };

    const hiddenErrors = preview ? preview.error_count - preview.errors.length : 0;
    const changes = preview?.ok ? describe(preview.summary) : [];

    return (
        <Modal
            isOpen={isOpen}
            onClose={close}
            title="Import products"
            size="lg"
            footer={
                <div className="flex justify-end gap-2">
                    <Button variant="outline" onClick={close} disabled={busy !== null}>Cancel</Button>
                    {preview?.ok ? (
                        <Button onClick={runImport} isLoading={busy === "importing"}>Import</Button>
                    ) : (
                        <Button onClick={check} disabled={!file} isLoading={busy === "checking"}>Check file</Button>
                    )}
                </div>
            }
        >
            <div className="space-y-4 text-sm text-neutral-700">
                <p>
                    Upload a CSV file with one row per variant. A handle your store already has updates that product; a new
                    handle adds one. Products not in the file are left as they are. Images are added in the product form.
                </p>
                <p>
                    <button type="button" onClick={onExport} className="font-semibold text-primary-600 hover:underline">
                        Export your products
                    </button>{" "}
                    to get a file with the right columns, edit it in a spreadsheet, and save it as CSV UTF-8.
                </p>

                <label className="block">
                    <span className="block text-xs font-semibold text-neutral-700 mb-1">CSV file</span>
                    <input
                        type="file"
                        accept=".csv,text/csv"
                        disabled={busy !== null}
                        onChange={(e) => {
                            chooseFile(e.target.files?.[0] ?? null);
                            // Cleared so choosing the same (edited) file again is noticed.
                            e.target.value = "";
                        }}
                        className="block w-full text-sm text-transparent file:mr-3 file:rounded-lg file:border-0 file:bg-neutral-100 file:px-3 file:py-2 file:font-semibold file:text-neutral-800"
                    />
                    {file && <span className="mt-1 block text-neutral-600">{file.name}</span>}
                </label>

                <label className="flex items-start gap-2">
                    <input
                        type="checkbox"
                        checked={updateStock}
                        disabled={busy !== null}
                        onChange={(e) => chooseUpdateStock(e.target.checked)}
                        className="mt-0.5"
                    />
                    <span>
                        <span className="font-semibold text-neutral-800">Update stock from file</span>
                        <span className="block text-neutral-600">
                            Leave this off unless you counted stock for this file. An exported file holds the stock at export
                            time, so importing it with this on brings back units sold since. New variants always take the
                            file's stock.
                        </span>
                    </span>
                </label>

                {preview?.ok && (
                    <div className="rounded-xl border border-emerald-200 bg-emerald-50 p-4" role="status">
                        <p className="flex items-center gap-2 font-semibold text-emerald-800">
                            <CheckCircle className="w-4 h-4" /> The file is ready to import
                        </p>
                        <ul className="mt-2 list-disc pl-6 text-emerald-900">
                            {(changes.length ? changes : ["Nothing to change"]).map((line) => <li key={line}>{line}</li>)}
                        </ul>
                    </div>
                )}

                {preview && !preview.ok && (
                    <div className="rounded-xl border border-red-200 bg-red-50 p-4" role="alert">
                        <p className="flex items-center gap-2 font-semibold text-red-800">
                            <AlertCircle className="w-4 h-4" /> {plural(preview.error_count, "problem")} to fix. Nothing was saved.
                        </p>
                        <ul className="mt-2 max-h-64 space-y-1 overflow-y-auto text-red-900">
                            {preview.errors.map((error, index) => (
                                <li key={index}>
                                    <span className="font-semibold">{error.row ? `Row ${error.row}` : "File"}:</span> {error.message}
                                </li>
                            ))}
                        </ul>
                        {hiddenErrors > 0 && <p className="mt-2 text-red-800">…and {hiddenErrors} more.</p>}
                        <p className="mt-2 text-red-800">Fix the file, choose it again and check it.</p>
                    </div>
                )}
            </div>
        </Modal>
    );
}
