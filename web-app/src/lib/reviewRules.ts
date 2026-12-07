/**
 * The rules reviews are checked against (IS 19000:2022, "Online Consumer Reviews"): shown to
 * shoppers on the product page and to the team where they approve and reject. A review is
 * rejected only for breaking these rules, never for being negative.
 */

/** Why a review can be rejected: the values the API accepts, with what the shopper and team read. */
export const REJECTION_REASONS = {
    spam_or_fake: 'Spam or a fake review',
    abusive: 'Abusive or offensive language',
    off_topic: 'Not about this product',
    personal_information: 'Contains personal information, like a phone number or address',
    author_requested_removal: 'The author asked for it to be removed',
    other: 'Breaks the review rules in another way',
} as const;

export type RejectionReason = keyof typeof REJECTION_REASONS;

/** Why a shopper reports a published review. */
export const REPORT_REASONS = {
    spam_or_fake: 'Spam or a fake review',
    abusive: 'Abusive or offensive language',
    off_topic: 'Not about this product',
    personal_information: 'Contains personal information',
    other: 'Something else',
} as const;

export type ReportReason = keyof typeof REPORT_REASONS;

export const REVIEW_RULES: string[] = [
    'Only customers who have received the product can review it.',
    'Every review is checked against these rules before it is shown. A review is never rejected for being negative.',
    'We reject reviews that are spam or fake, abusive or offensive, not about the product, or that contain personal information.',
    'We never change what a review says. If you edit your review it is checked again, and it says "Edited" once shown.',
    'Reviews are shown newest first, with the date they were written. You can sort them by rating.',
    'If a published review breaks these rules, you can report it. We check it and decide; reporting never hides it by itself.',
    'The store can reply to a review. A review we removed is kept for 180 days, then deleted.',
];
