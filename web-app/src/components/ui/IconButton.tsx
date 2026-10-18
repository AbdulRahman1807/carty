import { ButtonHTMLAttributes, forwardRef, ReactNode } from 'react';
import Spinner from './Spinner';

export interface IconButtonProps extends ButtonHTMLAttributes<HTMLButtonElement> {
  'aria-label': string; // Mandatory for accessibility
  variant?: 'default' | 'primary' | 'secondary' | 'ghost' | 'outline' | 'danger';
  size?: 'sm' | 'md' | 'lg';
  shape?: 'circle' | 'rounded';
  isLoading?: boolean;
  icon: ReactNode;
}

const IconButton = forwardRef<HTMLButtonElement, IconButtonProps>(
  (
    {
      'aria-label': ariaLabel,
      variant = 'default',
      size = 'md',
      shape = 'rounded',
      isLoading = false,
      icon,
      className = '',
      disabled,
      type = 'button',
      ...props
    },
    ref
  ) => {
    const baseStyles =
      'inline-flex items-center justify-center shrink-0 transition-all duration-200 focus:outline-none focus-visible:ring-2 focus-visible:ring-offset-2 active:scale-95 disabled:opacity-50 disabled:cursor-not-allowed disabled:active:scale-100';

    const variants = {
      default:
        'bg-white border border-neutral-200 text-neutral-700 hover:bg-neutral-50 hover:text-neutral-900 shadow-sm focus-visible:ring-primary-500',
      primary:
        'bg-gradient-to-r from-primary-600 to-primary-500 text-white hover:from-primary-700 hover:to-primary-600 shadow-md focus-visible:ring-primary-500',
      secondary:
        'bg-secondary-50 text-secondary-700 hover:bg-secondary-100 focus-visible:ring-secondary-500',
      ghost:
        'text-neutral-600 hover:text-neutral-900 hover:bg-neutral-100/80 active:bg-neutral-200/80 focus-visible:ring-neutral-400',
      outline:
        'border border-primary-500 text-primary-600 hover:bg-primary-50 focus-visible:ring-primary-500',
      danger:
        'text-error-600 hover:bg-error-50 hover:text-error-700 focus-visible:ring-error-500',
    };

    const sizes = {
      sm: 'w-8 h-8 text-sm p-1.5',
      md: 'w-10 h-10 text-base p-2',
      lg: 'w-12 h-12 text-lg p-2.5',
    };

    const shapes = {
      circle: 'rounded-full',
      rounded: 'rounded-xl',
    };

    return (
      <button
        ref={ref}
        type={type}
        aria-label={ariaLabel}
        disabled={disabled || isLoading}
        aria-busy={isLoading}
        className={`${baseStyles} ${variants[variant]} ${sizes[size]} ${shapes[shape]} ${className}`}
        {...props}
      >
        {isLoading ? (
          <Spinner size={size === 'lg' ? 'md' : 'xs'} color={variant === 'primary' ? 'white' : 'primary'} />
        ) : (
          <span className="flex items-center justify-center" aria-hidden="true">
            {icon}
          </span>
        )}
      </button>
    );
  }
);

IconButton.displayName = 'IconButton';

export default IconButton;
