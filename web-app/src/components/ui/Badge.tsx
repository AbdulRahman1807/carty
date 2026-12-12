import { HTMLAttributes, ReactNode } from 'react';
import { X } from 'lucide-react';

export interface BadgeProps extends HTMLAttributes<HTMLSpanElement> {
  variant?:
    | 'primary'
    | 'secondary'
    | 'success'
    | 'warning'
    | 'error'
    | 'neutral'
    | 'outline';
  size?: 'sm' | 'md' | 'lg';
  withDot?: boolean;
  onRemove?: () => void;
  removeAriaLabel?: string;
  leftIcon?: ReactNode;
}

export default function Badge({
  children,
  variant = 'primary',
  size = 'md',
  withDot = false,
  onRemove,
  removeAriaLabel = 'Remove tag',
  leftIcon,
  className = '',
  ...props
}: BadgeProps) {
  const baseStyles =
    'inline-flex items-center justify-center font-semibold rounded-full select-none transition-colors';

  const variants = {
    primary: 'bg-primary-100 text-primary-800 border border-primary-200/60',
    secondary: 'bg-secondary-100 text-secondary-800 border border-secondary-200/60',
    success: 'bg-success-50 text-success-700 border border-success-200/80',
    warning: 'bg-warning-50 text-warning-700 border border-warning-200/80',
    error: 'bg-error-50 text-error-700 border border-error-200/80',
    neutral: 'bg-neutral-100 text-neutral-700 border border-neutral-200',
    outline: 'bg-transparent text-neutral-700 border border-neutral-300',
  };

  const dotColors = {
    primary: 'bg-primary-600',
    secondary: 'bg-secondary-600',
    success: 'bg-success-500',
    warning: 'bg-warning-500',
    error: 'bg-error-500',
    neutral: 'bg-neutral-500',
    outline: 'bg-neutral-500',
  };

  const sizes = {
    sm: 'px-2 py-0.5 text-xs gap-1',
    md: 'px-2.5 py-0.5 text-xs sm:text-sm gap-1.5',
    lg: 'px-3.5 py-1 text-sm gap-2',
  };

  return (
    <span
      className={`${baseStyles} ${variants[variant]} ${sizes[size]} ${className}`}
      {...props}
    >
      {withDot && (
        <span
          className={`w-1.5 h-1.5 rounded-full shrink-0 ${dotColors[variant]}`}
          aria-hidden="true"
        />
      )}
      {leftIcon && <span className="inline-flex shrink-0">{leftIcon}</span>}
      <span>{children}</span>
      {onRemove && (
        <button
          type="button"
          onClick={(e) => {
            e.stopPropagation();
            onRemove();
          }}
          aria-label={removeAriaLabel}
          className="ml-0.5 -mr-1 p-0.5 rounded-full hover:bg-black/10 focus:outline-hidden focus-visible:ring-1 focus-visible:ring-current transition-colors"
        >
          <X className="w-3 h-3" />
        </button>
      )}
    </span>
  );
}
