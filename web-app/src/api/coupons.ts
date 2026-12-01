import { apiService } from './apiService';

export type CouponDiscountType = 'percentage' | 'fixed_amount';
/** What a shopper would find if they tried the code now. */
export type CouponState = 'active' | 'scheduled' | 'expired' | 'used_up' | 'off';

/** A discount code as the owner sees it. Amounts are exact decimal strings. */
export interface AdminCoupon {
    id: number;
    code: string;
    description: string | null;
    discount_type: CouponDiscountType;
    discount_value: string;
    min_subtotal: string;
    max_discount: string | null;
    starts_at: string | null;
    expires_at: string | null;
    /** Total uses allowed; null is no limit. */
    max_redemptions: number | null;
    max_redemptions_per_user: number;
    is_active: boolean;
    category: { id: number; name: string } | null;
    /** Orders that used it (placed or paid; cancelled ones give it back). */
    uses: number;
    state: CouponState;
    created_at: string;
}

export interface CouponPayload {
    code: string;
    description: string | null;
    discount_type: CouponDiscountType;
    discount_value: string;
    min_subtotal: string;
    max_discount: string | null;
    starts_at: string | null;
    expires_at: string | null;
    max_redemptions: number | null;
    max_redemptions_per_user: number;
    is_active: boolean;
    category_id: number | null;
}

/** Discount codes (Admin › Coupons, owner only). */
export const adminCouponsApi = {
    async list(): Promise<AdminCoupon[]> {
        const res = await apiService.get<AdminCoupon[]>('/admin/coupons');
        return res.data ?? [];
    },
    async create(coupon: CouponPayload): Promise<AdminCoupon> {
        const res = await apiService.post<AdminCoupon>('/admin/coupons', { coupon });
        if (!res.data) throw new Error('The coupon came back empty');
        return res.data;
    },
    async update(id: number, coupon: Partial<CouponPayload>): Promise<AdminCoupon> {
        const res = await apiService.patch<AdminCoupon>(`/admin/coupons/${id}`, { coupon });
        if (!res.data) throw new Error('The coupon came back empty');
        return res.data;
    },
    async remove(id: number): Promise<void> {
        await apiService.delete(`/admin/coupons/${id}`);
    },
};
