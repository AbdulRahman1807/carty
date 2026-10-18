import { HTMLAttributes } from 'react';

export interface PriceProps extends HTMLAttributes<HTMLDivElement> {
  amount: number | string;
  originalAmount?: number | string;
  currency?: string;
  locale?: string;
  size?: 'xs' | 'sm' | 'md' | 'lg' | 'xl';
  showDiscountBadge?: boolean;
}

export function formatCurrency(
  value: number | string,
  currency: string = 'INR',
  locale: string = 'en-IN'
): string {
  const num = typeof value === 'string' ? parseFloat(value) : value;
  if (isNaN(num)) return '₹0.00';

  try {
    return new Intl.NumberFormat(locale, {
      style: 'currency',
      currency: currency,
      maximumFractionDigits: 2,
      minimumFractionDigits: num % 1 === 0 ? 0 : 2,
    }).format(num);
  } catch {
    return `₹${num.toFixed(2)}`;
  }
}

export default function Price({
  amount,
  originalAmount,
  currency = 'INR',
  locale = 'en-IN',
  size = 'md',
  showDiscountBadge = false,
  className = '',
  ...props
}: PriceProps) {
  const currentNum = typeof amount === 'string' ? parseFloat(amount) : amount;
  const originalNum = originalAmount !== undefined
    ? typeof originalAmount === 'string'
      ? parseFloat(originalAmount)
      : originalAmount
    : undefined;

  const formattedCurrent = formatCurrency(currentNum, currency, locale);
  const formattedOriginal = originalNum !== undefined ? formatCurrency(originalNum, currency, locale) : null;

  const hasDiscount = originalNum !== undefined && originalNum > currentNum;
  const discountPercent = hasDiscount
    ? Math.round(((originalNum - currentNum) / originalNum) * 100)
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
