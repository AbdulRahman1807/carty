import { apiService } from './apiService';
import type { Review, ReviewInput } from './reviews';
import type { ImageLike } from '../utils/images';

/** One product of the order, with its review (if written) and whether it can still be reviewed. */
export interface OrderReviewItem {
    product_id: number;
    name: string;
    slug: string;
    image: ImageLike | null;
    can_review: boolean;
    reason: string | null;
    /** Why it can't be reviewed (or already was), in words for the shopper. */
    message: string | null;
    review: Review | null;
}

export interface OrderReviewPage {
    order_number: string;
    store_name: string | null;
    delivered_at: string | null;
    items: OrderReviewItem[];
}

const base = (token: string) => `/order_reviews/${encodeURIComponent(token)}`;

/**
 * Reviewing an order's products from the link in the review request email. The signed token is the
 * only credential: it needs no sign-in, so guests can review, and it opens no other part of the order.
 */
export const orderReviewsApi = {
    async get(token: string): Promise<OrderReviewPage> {
        const res = await apiService.get<OrderReviewPage>(base(token));
        if (!res.data) throw new Error('The review page came back empty');
        return res.data;
    },
    async create(token: string, productId: number, review: ReviewInput): Promise<Review> {
        const res = await apiService.post<Review>(`${base(token)}/reviews`, { product_id: productId, review });
        if (!res.data) throw new Error('The review came back empty');
        return res.data;
    },
    async update(token: string, id: number, review: ReviewInput): Promise<Review> {
        const res = await apiService.patch<Review>(`${base(token)}/reviews/${id}`, { review });
        if (!res.data) throw new Error('The review came back empty');
        return res.data;
    },
    async remove(token: string, id: number): Promise<void> {
        await apiService.delete(`${base(token)}/reviews/${id}`);
    },
};
