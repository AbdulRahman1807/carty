import { Star } from 'lucide-react';

interface StarRatingProps {
    /** 0 to 5, fractions allowed (4.3 fills the fifth star by a third). */
    value: number;
    /** Icon size in pixels. */
    size?: number;
    className?: string;
}

/** Read-only stars. Screen readers get the rating as text. */
export default function StarRating({ value, size = 16, className = '' }: StarRatingProps) {
    const rating = Math.min(5, Math.max(0, value));
    return (
        <span className={`inline-flex items-center ${className}`} role="img" aria-label={`Rated ${rating.toFixed(1)} out of 5`}>
            {[0, 1, 2, 3, 4].map((index) => {
                const fill = Math.min(1, Math.max(0, rating - index));
                return (
                    <span key={index} className="relative inline-block" style={{ width: size, height: size }} aria-hidden="true">
                        <Star className="absolute inset-0 text-gray-300" style={{ width: size, height: size }} />
                        <span className="absolute inset-y-0 left-0 overflow-hidden" style={{ width: `${fill * 100}%` }}>
                            <Star className="fill-amber-400 text-amber-400" style={{ width: size, height: size }} />
                        </span>
                    </span>
                );
            })}
        </span>
    );
}
