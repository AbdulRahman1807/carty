import { apiService } from "./apiService";
import type { Order } from "./order";

/** One of a customer's saved delivery addresses, as the admin sees it. */
export interface CustomerAddress {
    id: number;
    full_name: string;
    phone_number: string;
    address_line_1: string;
    address_line_2?: string | null;
    city: string;
    state?: string | null;
    postal_code?: string | null;
    country: string;
    is_default?: boolean;
}

/** A delivery address typed in by the store team (the order's address snapshot format). */
export interface TypedAddress {
    full_name: string;
    phone: string;
    address: string;
    city: string;
    state: string;
    zip_code: string;
    country: string;
}

export interface StaffOrderPayload {
    customer_id: number;
    /** One of the customer's saved addresses, or */
    address_id?: number;
    /** an address typed in by the team. */
    shipping_address?: TypedAddress;
    items: { product_id: number; product_variant_id: number; quantity: number }[];
    /** The total the team was shown (exact decimal string); the server refuses the order if it changed. */
    expected_total: string;
    /** "online" (default): the customer is emailed a link to pay. "cash_on_delivery": confirmed at once. */
    payment_method?: "online" | "cash_on_delivery";
}

/**
 * Orders the store team creates for a customer. The server prices the order and reserves the
 * stock; the customer is emailed a link and pays online (Razorpay), or, if the store offers
 * it, pays the courier in cash on delivery.
 */
export const StaffOrderAPI = {
    create(payload: StaffOrderPayload) {
        return apiService.post<Order>("/admin/orders", payload);
    },

    customerAddresses(customerId: number) {
        return apiService.get<CustomerAddress[]>(`/admin/customers/${customerId}/addresses`);
    },
};

/** A saved address in the order's address snapshot format, for pricing previews. */
export function addressSnapshot(address: CustomerAddress): TypedAddress {
    return {
        full_name: address.full_name,
        phone: address.phone_number,
        address: [address.address_line_1, address.address_line_2].filter(Boolean).join(", "),
        city: address.city,
        state: address.state ?? "",
        zip_code: address.postal_code ?? "",
        country: address.country || "IN",
    };
}
