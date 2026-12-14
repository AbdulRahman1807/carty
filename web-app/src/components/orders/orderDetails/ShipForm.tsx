import type { Courier, StatusChange } from "../../../api/order";
import Button from "../../ui/Button";

/** The ship form's courier choice when the courier isn't in the store's list. */
const OTHER_COURIER = "__other__";

export interface ShippingDraft {
    courier: string;
    carrier_name: string;
    tracking_number: string;
    tracking_url: string;
}

interface Props {
    shipping: ShippingDraft;
    setShipping: (shipping: ShippingDraft | null) => void;
    couriers: Courier[];
    isLoading?: boolean;
    onUpdateStatus: (change: StatusChange) => Promise<boolean>;
}

/** Marking the order shipped: the courier and tracking number, emailed to the customer. */
export default function ShipForm({ shipping, setShipping, couriers, isLoading, onUpdateStatus }: Props) {
    const selectedCourier = couriers.find((c) => c.name === shipping?.courier);

    return (
        <div className="mt-4 rounded-xl border border-neutral-200 bg-white p-4 space-y-3">
            <p className="text-sm font-semibold text-neutral-900">Shipping details (emailed to the customer)</p>
            <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
                <select
                    aria-label="Courier"
                    className="rounded-lg border border-neutral-300 px-3 py-2 text-sm bg-white"
                    value={
                        couriers.some((c) => c.name === shipping.courier) || shipping.courier === ""
                            ? shipping.courier
                            : OTHER_COURIER
                    }
                    onChange={(e) => {
                        const value = e.target.value;
                        setShipping({
                            ...shipping,
                            courier: value === OTHER_COURIER ? OTHER_COURIER : value,
                            carrier_name: value === OTHER_COURIER ? "" : value,
                            tracking_url: "",
                        });
                    }}
                >
                    <option value="" disabled>Choose the courier</option>
                    {couriers.map((c) => (
                        <option key={c.code} value={c.name}>{c.name}</option>
                    ))}
                    <option value={OTHER_COURIER}>Other courier</option>
                </select>
                <input aria-label="Tracking number" placeholder="Tracking (AWB) number" className="rounded-lg border border-neutral-300 px-3 py-2 text-sm" value={shipping.tracking_number} onChange={(e) => setShipping({ ...shipping, tracking_number: e.target.value })} />
                {selectedCourier ? (
                    <p className="text-xs text-neutral-500 self-center">
                        {selectedCourier.links_to_shipment
                            ? "The tracking link is made from the number."
                            : `The link opens ${selectedCourier.name}'s tracking page, where the customer enters the number.`}
                    </p>
                ) : (
                    <input aria-label="Tracking link" placeholder="Tracking link (optional)" className="rounded-lg border border-neutral-300 px-3 py-2 text-sm" value={shipping.tracking_url} onChange={(e) => setShipping({ ...shipping, tracking_url: e.target.value })} />
                )}
            </div>
            {!selectedCourier && shipping.courier !== "" && (
                <input aria-label="Courier name" placeholder="Courier name" className="w-full sm:w-1/3 rounded-lg border border-neutral-300 px-3 py-2 text-sm" value={shipping.carrier_name} onChange={(e) => setShipping({ ...shipping, carrier_name: e.target.value })} />
            )}
            <div className="flex justify-end gap-2">
                <Button size="sm" variant="outline" onClick={() => setShipping(null)} disabled={isLoading}>Back</Button>
                <Button
                    size="sm"
                    isLoading={isLoading}
                    disabled={!shipping.carrier_name.trim() || !shipping.tracking_number.trim()}
                    onClick={async () => {
                        const shipped = await onUpdateStatus({
                            status: "shipped",
                            carrier_name: shipping.carrier_name.trim(),
                            tracking_number: shipping.tracking_number.trim(),
                            // A listed courier's link is built by the server from the number.
                            tracking_url: selectedCourier ? undefined : shipping.tracking_url.trim() || undefined,
                        });
                        if (shipped) setShipping(null);
                    }}
                >
                    Mark shipped
                </Button>
            </div>
        </div>
    );
}
