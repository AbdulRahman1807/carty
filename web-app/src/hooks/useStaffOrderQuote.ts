import { useQuery } from "@tanstack/react-query";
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

/**
 * The server's price for a staff order (the quote checkout uses), asked for again a moment after
 * the items or the delivery address change.
 */
export function useStaffOrderQuote(
    customer: User | null,
    items: StaffOrderPayload["items"],
    deliveryAddress: TypedAddress | null,
) {
    const quoteKey = useDebouncedValue(JSON.stringify({ items, address: deliveryAddress }), 400);
    const { items: quoteItems, address } = JSON.parse(quoteKey) as { items: StaffOrderPayload["items"]; address: TypedAddress | null };
    const ready = Boolean(customer && address && quoteItems.length > 0);

    const { data, error, isFetching } = useQuery({
        queryKey: ["staff-order-quote", quoteKey],
        queryFn: async () => {
            const res: { success?: boolean; data?: StaffOrderQuote; message?: string } =
                await orderService.previewOrder({ items: quoteItems, shipping_address: address! });
            if (res.success && res.data && res.data.serviceable !== false) return res.data;
            throw new Error(res.data?.error_message || res.message || "This order can't be priced.");
        },
        enabled: ready,
        retry: false,
    });

    return {
        quote: ready ? data ?? null : null,
        quoteError: ready && error ? (error as { message?: string }).message || "This order can't be priced." : null,
        quoting: ready && isFetching,
    };
}
