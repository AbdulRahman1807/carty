import { apiService } from './apiService';
import type { RejectionReason, ReportReason } from '../lib/reviewRules';

export type ReviewStatus = 'pending' | 'approved' | 'rejected';

/** A review as the shopper sees it: the author is "Riya S.", never an email. */
export interface Review {
    id: number;
    product_id: number;
    rating: number;
    title: string | null;
    body: string;
    status: ReviewStatus;
    /** The author received the product (every new review is from one). */
    is_verified_purchase: boolean;
    rejection_reason: RejectionReason | null;
    /** When the author last changed their review; null if never. */
    edited_at: string | null;
    created_at: string;
    customer_name: string;
    /** The store's public answer, signed with the store's name; null if it hasn't replied. */
    reply_body: string | null;
    replied_at: string | null;
    reply_author: string | null;
}

export interface RatingAggregates {
    reviews_count: number;
    average_rating: number;
    /** How many reviews gave 1 to 5 stars, keyed "1" to "5". */
    rating_distribution: Record<string, number>;
}

export interface ReviewsPage {
    data: Review[];
    meta: {
        current_page: number;
        per_page: number;
        total_pages: number;
        total_count: number;
        rating_aggregates: RatingAggregates;
    };
}

/** Whether this shopper can review the product, and if not, why; plus their own review. */
export interface ReviewEligibility {
    can_review: boolean;
    reason: 'not_signed_in' | 'guest' | 'store_team' | 'wrong_store' | 'not_purchased' | 'already_reviewed' | null;
    message: string | null;
    review: Review | null;
}

export interface ReviewInput {
    rating: number;
    title: string;
    body: string;
}

/** A review in the team's list, with who wrote it and what it's about. */
export interface AdminReview extends Review {
    moderation_note: string | null;
    moderated_at: string | null;
    product_name: string | null;
    product_slug: string | null;
    /** The author's account; null for a guest, whose review belongs to the order. */
    user_id: number | null;
    /** Who wrote it: the account's name and email, or for a guest the order's. */
    author_name: string | null;
    author_email: string | null;
    /** What shoppers reported about it that the team hasn't decided on yet. */
    open_reports: { reason: ReportReason; note: string | null; created_at: string }[];
}

export interface AdminReviewsPage {
    data: AdminReview[];
    meta: {
        current_page: number;
        total_pages: number;
        total_count: number;
        /** How many reviews each tab holds; "pending" is what waits for the team. */
        status_counts: Record<ReviewStatus, number>;
        /** Published reviews with an open report. */
        reported_count: number;
    };
}

/** How the public review list is ordered and cut down; the default is newest first, every rating. */
export interface ReviewListOptions {
    sort?: 'newest' | 'highest' | 'lowest';
    /** 4 shows only 4 and 5 star reviews. */
    minRating?: number;
}

/** Product reviews: reading and writing them (storefront) and approving them (admin). */
export const reviewsApi = {
    async list(productId: number | string, page = 1, options: ReviewListOptions = {}): Promise<ReviewsPage> {
        const res = await apiService.get<ReviewsPage>(`/products/${productId}/reviews`, {
            page,
            sort: options.sort && options.sort !== 'newest' ? options.sort : undefined,
            min_rating: options.minRating,
        });
        if (!res.data) throw new Error('The reviews came back empty');
        return res.data;
    },
    async eligibility(productId: number | string): Promise<ReviewEligibility> {
        const res = await apiService.get<ReviewEligibility>(`/products/${productId}/reviews/eligibility`);
        if (!res.data) throw new Error('The review check came back empty');
        return res.data;
    },
    async create(productId: number | string, review: ReviewInput): Promise<Review> {
        const res = await apiService.post<Review>(`/products/${productId}/reviews`, { review });
        if (!res.data) throw new Error('The review came back empty');
        return res.data;
    },
    async update(productId: number | string, id: number, review: ReviewInput): Promise<Review> {
        const res = await apiService.patch<Review>(`/products/${productId}/reviews/${id}`, { review });
        if (!res.data) throw new Error('The review came back empty');
        return res.data;
    },
    async remove(productId: number | string, id: number): Promise<void> {
        await apiService.delete(`/products/${productId}/reviews/${id}`);
    },

    /** Tells the team a published review breaks the rules (signed in; once per review). */
    async report(productId: number | string, id: number, input: { reason: ReportReason; note?: string }): Promise<void> {
        await apiService.post(`/products/${productId}/reviews/${id}/report`, { report: input });
    },
    async reply(id: number, replyBody: string): Promise<AdminReview> {
        const res = await apiService.patch<AdminReview>(`/reviews/${id}/reply`, { reply_body: replyBody });
        if (!res.data) throw new Error('The review came back empty');
        return res.data;
    },

    async adminList(filter: ReviewStatus | 'reported', page = 1, perPage = 10): Promise<AdminReviewsPage> {
        const filters = filter === 'reported' ? { reported: true } : { status: filter };
        const res = await apiService.get<AdminReviewsPage>('/reviews', { ...filters, page, per_page: perPage });
        if (!res.data) throw new Error('The reviews came back empty');
        return res.data;
    },
    async moderate(id: number, status: ReviewStatus, details: { rejection_reason?: RejectionReason; moderation_note?: string } = {}): Promise<AdminReview> {
        const res = await apiService.patch<AdminReview>(`/reviews/${id}/moderate`, { status, ...details });
        if (!res.data) throw new Error('The review came back empty');
        return res.data;
    },
};
