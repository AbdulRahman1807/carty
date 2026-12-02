import { Star } from 'lucide-react';

interface StarInputProps {
    value: number;
    onChange: (rating: number) => void;
    /** Names the group for screen readers. */
    label: string;
}

const WORDS = ['', 'Poor', 'Fair', 'Good', 'Very good', 'Excellent'];

/** Pick 1 to 5 stars: buttons in a radio group, so the keyboard and screen readers work. */
export default function StarInput({ value, onChange, label }: StarInputProps) {
    return (
        <div>
            <div role="radiogroup" aria-label={label} className="flex items-center gap-1">
                {[1, 2, 3, 4, 5].map((rating) => (
                    <button
                        key={rating}
                        type="button"
                        role="radio"
                        aria-checked={value === rating}
                        aria-label={`${rating} ${rating === 1 ? 'star' : 'stars'}, ${WORDS[rating]}`}
                        onClick={() => onChange(rating)}
                        className="p-1 rounded-lg hover:bg-amber-50 focus-visible:outline-2"
                    >
                        <Star className={`w-7 h-7 ${rating <= value ? 'fill-amber-400 text-amber-400' : 'text-gray-300'}`} />
                    </button>
                ))}
            </div>
            <p className="mt-1 h-4 text-xs text-gray-500" aria-live="polite">{WORDS[value]}</p>
        </div>
    );
}
