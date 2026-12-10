import Button from "../../ui/Button";

export interface ReturnDraft {
    reason: string;
    restock: boolean;
}

interface Props {
    returning: ReturnDraft;
    setReturning: (returning: ReturnDraft | null) => void;
    isCashOnDelivery: boolean;
    saving: boolean;
    onSave: () => void;
}

/** Recording a parcel the courier brought back undelivered (RTO). */
export default function ReturnToOriginForm({ returning, setReturning, isCashOnDelivery, saving, onSave }: Props) {
    return (
        <div className="mt-4 rounded-xl border border-amber-200 bg-white p-4 space-y-3">
            <div>
                <p className="text-sm font-semibold text-neutral-900">The courier couldn't deliver this order (RTO)</p>
                <p className="text-xs text-neutral-500 mt-0.5">
                    {isCashOnDelivery
                        ? "The order is cancelled. It was never paid, so there's nothing to refund; its tax invoice is reversed with a credit note."
                        : "The order is cancelled and the customer is refunded in full."}{" "}
                    The customer is emailed.
                </p>
            </div>
            <input
                aria-label="Why it couldn't be delivered"
                placeholder="Why it couldn't be delivered (e.g. customer refused, not reachable)"
                maxLength={500}
                className="w-full rounded-lg border border-neutral-300 px-3 py-2 text-sm"
                value={returning.reason}
                onChange={(e) => setReturning({ ...returning, reason: e.target.value })}
            />
            <label className="flex items-center gap-2 text-sm text-neutral-700">
                <input
                    type="checkbox"
                    checked={returning.restock}
                    onChange={(e) => setReturning({ ...returning, restock: e.target.checked })}
                />
                Put the items back in stock
            </label>
            <div className="flex justify-end gap-2">
                <Button size="sm" variant="outline" onClick={() => setReturning(null)} disabled={saving}>Back</Button>
                <Button size="sm" isLoading={saving} onClick={onSave}>Mark returned</Button>
            </div>
        </div>
    );
}
