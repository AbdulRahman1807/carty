import { useEffect, useState, type Dispatch, type SetStateAction } from "react";
import type { User } from "../api/users";
import type { StaffOrderPayload, TypedAddress } from "../api/staffOrders";
import { orderService } from "../services/orderService";
import { useDebouncedValue } from "./useDebouncedValue";
import type { Money } from "../lib/money";

export interface StaffOrderQuote {
    subtotal: Money;
    shipping_fee: Money;
    tax: Money;
    tax_inclusive?: boolean;
    total: Money;
    serviceable?: boolean;
    error_message?: string | null;
    cash_on_delivery?: { available: boolean; reason: string | null };
}

type PaymentMethod = "online" | "cash_on_delivery";

/**
 * The server's price for a staff order (the quote checkout uses), asked for again a moment after
 * the items or the delivery address change. A quote that doesn't offer cash on delivery switches
 * the order back to paying online.
 */
export function useStaffOrderQuote(
    customer: User | null,
    items: StaffOrderPayload["items"],
    deliveryAddress: TypedAddress | null,
    setPaymentMethod: Dispatch<SetStateAction<PaymentMethod>>,
) {
    const [quote, setQuote] = useState<StaffOrderQuote | null>(null);
    const [quoteError, setQuoteError] = useState<string | null>(null);
    const [quoting, setQuoting] = useState(false);

    const quoteKey = useDebouncedValue(JSON.stringify({ items, address: deliveryAddress }), 400);
    useEffect(() => {
        const { items: quoteItems, address } = JSON.parse(quoteKey) as { items: StaffOrderPayload["items"]; address: TypedAddress | null };
        setQuote(null);
        setQuoteError(null);
        if (!customer || !address || quoteItems.length === 0) return;

        let current = true;
        setQuoting(true);
        orderService.previewOrder({ items: quoteItems, shipping_address: address })
            .then((res: { success?: boolean; data?: StaffOrderQuote; message?: string }) => {
                if (!current) return;
                if (res.success && res.data && res.data.serviceable !== false) {
                    setQuote(res.data);
                    if (!res.data.cash_on_delivery?.available) setPaymentMethod("online");
                }
                else setQuoteError(res.data?.error_message || res.message || "This order can't be priced.");
            })
            .catch((err: { message?: string }) => {
                if (current) setQuoteError(err?.message || "This order can't be priced.");
            })
            .finally(() => {
                if (current) setQuoting(false);
            });
        return () => {
            current = false;
        };
    }, [quoteKey, customer, setPaymentMethod]);

    return { quote, quoteError, quoting };
}
