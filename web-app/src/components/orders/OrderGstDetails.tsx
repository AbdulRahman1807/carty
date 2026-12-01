import { useState } from "react";
import { AlertTriangle, Download, Info, Receipt } from "lucide-react";
import { toast } from "react-toastify/unstyled";
import type { Order } from "../../api/order";
import { orderService } from "../../services/orderService";
import { apiErrorMessage } from "../../utils/apiError";
import { saveBlob } from "../../utils/download";
import { gstSummary } from "../../utils/tax";
import { formatMoney, type Money } from "../../lib/money";

// Tax documents always show paise.
const inr = (v: Money | null | undefined) => formatMoney(v, { showPaise: true });

const formatDate = (value?: string | null) => {
    if (!value) return null;
    const d = new Date(value);
    return Number.isNaN(d.getTime()) ? null : d.toLocaleDateString("en-IN", { day: "numeric", month: "short", year: "numeric" });
};

/**
 * Admin-only GST breakdown: invoice, supply type, place of supply, tax components, pricing
 * warnings recorded at checkout (e.g. PIN/state mismatch) and credit notes issued for refunds.
 * Read-only: nothing here changes how the order was taxed.
 */
export default function OrderGstDetails({ order }: { order: Order }) {
    // Which document is downloading: "invoice", or a credit note's id.
    const [downloading, setDownloading] = useState<"invoice" | number | null>(null);
    const gst = gstSummary(order);
    const creditNotes = order?.credit_notes ?? [];
    if (!gst && !order?.invoice_number && creditNotes.length === 0) return null;

    const invoicedOn = formatDate(order?.invoiced_at);

    const download = async (target: "invoice" | number) => {
        setDownloading(target);
        try {
            const { blob, filename } = target === "invoice"
                ? await orderService.downloadInvoice(order.id)
                : await orderService.downloadCreditNote(order.id, target);
            saveBlob(blob, filename);
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "Couldn't download the document"));
        } finally {
            setDownloading(null);
        }
    };

    return (
        <div data-testid="order-gst-details">
            <h3 className="text-sm font-semibold text-neutral-900 mb-4 flex items-center gap-2">
                <Receipt className="w-4 h-4" />
                GST &amp; Invoice
            </h3>

            <div className="border border-neutral-100 rounded-2xl p-4 space-y-4 text-sm">
                {gst?.notices.map((notice) => (
                    <div
                        key={notice.code}
                        role={notice.severity === "warning" ? "alert" : "status"}
                        className={`flex items-start gap-2 rounded-xl border px-3 py-2 text-xs ${
                            notice.severity === "warning"
                                ? "border-amber-200 bg-amber-50 text-amber-900"
                                : "border-sky-200 bg-sky-50 text-sky-900"
                        }`}
                    >
                        {notice.severity === "warning" ? (
                            <AlertTriangle className="mt-0.5 h-3.5 w-3.5 shrink-0 text-amber-600" />
                        ) : (
                            <Info className="mt-0.5 h-3.5 w-3.5 shrink-0 text-sky-600" />
                        )}
                        <span>{notice.message}</span>
                    </div>
                ))}

                <dl className="grid grid-cols-1 sm:grid-cols-2 gap-x-6 gap-y-3">
                    <div>
                        <dt className="text-xs text-neutral-500">Tax invoice</dt>
                        <dd className="font-medium text-neutral-900">
                            {order?.invoice_number ? (
                                <>
                                    <span className="font-mono">{order.invoice_number}</span>
                                    {invoicedOn && <span className="text-neutral-500 font-normal"> · {invoicedOn}</span>}
                                    <button
                                        type="button"
                                        onClick={() => download("invoice")}
                                        disabled={downloading !== null}
                                        className="ml-2 inline-flex items-center gap-1 text-xs font-semibold text-primary-600 hover:underline disabled:opacity-50"
                                    >
                                        <Download className="h-3.5 w-3.5" />
                                        {downloading === "invoice" ? "Downloading…" : "Download PDF"}
                                    </button>
                                </>
                            ) : (
                                <span className="text-neutral-500 font-normal">Not issued yet (issued when paid, or when shipped for cash on delivery)</span>
                            )}
                        </dd>
                    </div>
                    {gst && (
                        <>
                            <div>
                                <dt className="text-xs text-neutral-500">Supply type</dt>
                                <dd className="font-medium text-neutral-900">{gst.supplyTypeLabel}</dd>
                            </div>
                            <div>
                                <dt className="text-xs text-neutral-500">Store GST state</dt>
                                <dd className="font-medium text-neutral-900">{gst.sellerState ?? "Not set"}</dd>
                            </div>
                            <div>
                                <dt className="text-xs text-neutral-500">Place of supply</dt>
                                <dd className="font-medium text-neutral-900">{gst.placeOfSupply ?? "Unknown"}</dd>
                            </div>
                        </>
                    )}
                </dl>

                {gst && (
                    <div className="border-t border-neutral-100 pt-3 space-y-1.5">
                        <div className="flex justify-between text-xs text-neutral-500">
                            <span>Taxable value</span>
                            <span className="font-semibold text-neutral-900">{inr(gst.taxableAmount)}</span>
                        </div>
                        {gst.components.map((c) => (
                            <div key={c.label} className="flex justify-between text-xs text-neutral-500">
                                <span>{c.label}</span>
                                <span className="font-semibold text-neutral-900">{inr(c.amount)}</span>
                            </div>
                        ))}
                        <div className="flex justify-between text-xs font-semibold text-neutral-900">
                            <span>Total GST {gst.inclusive ? "(included in prices)" : "(added to prices)"}</span>
                            <span>{inr(gst.taxAmount)}</span>
                        </div>
                    </div>
                )}

                {creditNotes.length > 0 && (
                    <div className="border-t border-neutral-100 pt-3">
                        <p className="text-xs font-semibold text-neutral-500 uppercase tracking-wider mb-2">Credit notes</p>
                        <ul className="space-y-2">
                            {creditNotes.map((cn) => {
                                const split = [
                                    Number(cn.cgst) > 0 ? `CGST ${inr(cn.cgst)}` : null,
                                    Number(cn.sgst) > 0 ? `SGST ${inr(cn.sgst)}` : null,
                                    Number(cn.igst) > 0 ? `IGST ${inr(cn.igst)}` : null,
                                ].filter(Boolean).join(" · ");
                                return (
                                    <li key={cn.id} className="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-0.5 text-xs">
                                        <span>
                                            <span className="font-mono font-medium text-neutral-900">{cn.credit_note_number}</span>
                                            {formatDate(cn.issued_at) && <span className="text-neutral-500"> · {formatDate(cn.issued_at)}</span>}
                                        </span>
                                        <span className="text-neutral-600">
                                            {inr(cn.amount)} credited · GST reversed {inr(cn.tax_amount)}
                                            {split && <span className="text-neutral-500"> ({split})</span>}
                                            <button
                                                type="button"
                                                onClick={() => download(cn.id)}
                                                disabled={downloading !== null}
                                                className="ml-2 inline-flex items-center gap-1 font-semibold text-primary-600 hover:underline disabled:opacity-50"
                                            >
                                                <Download className="h-3.5 w-3.5" />
                                                {downloading === cn.id ? "Downloading…" : "PDF"}
                                            </button>
                                        </span>
                                    </li>
                                );
                            })}
                        </ul>
                    </div>
                )}
            </div>
        </div>
    );
}
