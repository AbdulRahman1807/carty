import { useId, useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { type Review, type ReviewInput } from '../../api/reviews';
import { apiErrorMessage } from '../../utils/apiError';
import { useStorefront } from '../../contexts/useStorefront';
import Button from '../ui/Button';
import Input from '../ui/Input';
import StarInput from './StarInput';

const BODY_LIMIT = 5000;

interface ReviewFormProps {
    /** The review being edited; none for a new one. */
    review: Review | null;
    /** Saves the review (new or edited) and returns it; where it goes depends on who's writing. */
    submit: (input: ReviewInput) => Promise<Review>;
    onSaved: (review: Review) => void;
    onCancel: () => void;
}

/** Rating, headline and text for a review. Edits are checked again, and the form says so. */
export default function ReviewForm({ review, submit, onSaved, onCancel }: ReviewFormProps) {
    const bodyId = useId();
    const { review_prompt: prompt } = useStorefront().config.wording;
    const [rating, setRating] = useState(review?.rating ?? 0);
    const [title, setTitle] = useState(review?.title ?? '');
    const [body, setBody] = useState(review?.body ?? '');
    const [error, setError] = useState<string | null>(null);
    const [saving, setSaving] = useState(false);

    const save = async (e: React.FormEvent) => {
        e.preventDefault();
        if (rating < 1) return setError('Choose a star rating.');
        if (!body.trim()) return setError('Tell others what you thought of it.');
        setError(null);
        setSaving(true);
        try {
            const saved = await submit({ rating, title: title.trim(), body: body.trim() });
            toast.success("Thanks! Your review will appear once it's been checked.");
            onSaved(saved);
        } catch (err: unknown) {
            setError(apiErrorMessage(err, "We couldn't save your review. Please try again."));
        } finally {
            setSaving(false);
        }
    };

    return (
        <form onSubmit={save} className="space-y-4 rounded-2xl border border-gray-200 bg-white p-5">
            <div>
                <p className="text-sm font-semibold text-gray-800 mb-1">Your rating</p>
                <StarInput value={rating} onChange={setRating} label="Your rating" />
            </div>
            <Input label="Headline (optional)" value={title} onChange={(e) => setTitle(e.target.value)} maxLength={255} placeholder="What stood out?" />
            <div className="space-y-1.5">
                <label htmlFor={bodyId} className="block text-sm font-medium text-gray-700">Your review</label>
                <textarea
                    id={bodyId}
                    value={body}
                    onChange={(e) => setBody(e.target.value)}
                    maxLength={BODY_LIMIT}
                    rows={5}
                    placeholder={`${prompt} Please don't include phone numbers or addresses.`}
                    className="w-full rounded-xl border border-gray-300 px-3.5 py-2.5 text-sm focus:outline-hidden focus:ring-2 focus:ring-indigo-500"
                />
                <p className="text-right text-xs text-gray-400">{body.length} / {BODY_LIMIT}</p>
            </div>
            {review && (
                <p className="text-xs text-gray-500">
                    Editing sends your review back to be checked again, and it says "Edited" once it's shown.
                </p>
            )}
            {error && <p role="alert" className="text-sm text-red-600">{error}</p>}
            <div className="flex gap-3">
                <Button type="submit" isLoading={saving} disabled={saving}>{review ? 'Save changes' : 'Submit review'}</Button>
                <Button type="button" variant="outline" onClick={onCancel} disabled={saving}>Cancel</Button>
            </div>
        </form>
    );
}
