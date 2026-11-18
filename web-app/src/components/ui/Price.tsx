import { HTMLAttributes } from 'react';
import { formatPaise, toPaise, type Money } from '../../lib/money';

export interface PriceProps extends HTMLAttributes<HTMLDivElement> {
  amount: Money;
  originalAmount?: Money;
  size?: 'xs' | 'sm' | 'md' | 'lg' | 'xl';
  showDiscountBadge?: boolean;
}

export default function Price({
  amount,
  originalAmount,
  size = 'md',
  showDiscountBadge = false,
  className = '',
  ...props
}: PriceProps) {
  const currentPaise = toPaise(amount);
  const originalPaise = originalAmount !== undefined ? toPaise(originalAmount) : undefined;

  const formattedCurrent = formatPaise(currentPaise);
  const formattedOriginal = originalPaise !== undefined ? formatPaise(originalPaise) : null;

  const hasDiscount = originalPaise !== undefined && originalPaise > currentPaise;
  const discountPercent = hasDiscount
    ? Math.round(((originalPaise - currentPaise) / originalPaise) * 100)
    : 0;

  const sizeClasses = {
    xs: {
      current: 'text-xs font-semibold',
      original: 'text-[10px]',
      badge: 'text-[9px] px-1 py-0.2',
    },
    sm: {
      current: 'text-sm font-semibold',
      original: 'text-xs',
      badge: 'text-[10px] px-1.5 py-0.5',
    },
    md: {
      current: 'text-base sm:text-lg font-bold',
      original: 'text-xs sm:text-sm',
      badge: 'text-xs px-2 py-0.5',
    },
    lg: {
      current: 'text-xl sm:text-2xl font-extrabold',
      original: 'text-sm sm:text-base',
      badge: 'text-xs px-2.5 py-0.5',
    },
    xl: {
      current: 'text-2xl sm:text-3xl lg:text-4xl font-extrabold',
      original: 'text-base sm:text-lg',
      badge: 'text-sm px-3 py-1',
    },
  };

  const ariaDescription = hasDiscount
    ? `Price: ${formattedCurrent}, discounted from ${formattedOriginal}, ${discountPercent}% off`
    : `Price: ${formattedCurrent}`;

  return (
    <div
      aria-label={ariaDescription}
      className={`inline-flex items-baseline gap-2 flex-wrap ${className}`}
      {...props}
    >
      <span className={`text-neutral-900 tracking-tight ${sizeClasses[size].current}`}>
        {formattedCurrent}
      </span>

      {hasDiscount && formattedOriginal && (
        <span
          aria-hidden="true"
          className={`text-neutral-400 line-through font-normal ${sizeClasses[size].original}`}
        >
          {formattedOriginal}
        </span>
      )}

      {hasDiscount && showDiscountBadge && (
        <span
          aria-hidden="true"
          className={`font-semibold bg-success-50 text-success-700 rounded-md border border-success-200/80 ${sizeClasses[size].badge}`}
        >
          {discountPercent}% OFF
        </span>
      )}
    </div>
  );
}
