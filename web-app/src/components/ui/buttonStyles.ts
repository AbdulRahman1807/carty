// How a button looks, for <Button> and for links styled as one (<ButtonLink>).

export type ButtonVariant = 'primary' | 'secondary' | 'outline' | 'ghost' | 'danger' | 'subtle';
export type ButtonSize = 'sm' | 'md' | 'lg';

const baseStyles =
  'inline-flex items-center justify-center gap-2 font-semibold rounded-xl transition-all duration-200 select-none focus:outline-hidden focus-visible:ring-2 focus-visible:ring-offset-2 active:scale-[0.98] disabled:opacity-50 disabled:cursor-not-allowed disabled:active:scale-100 disabled:shadow-none';

const variants: Record<ButtonVariant, string> = {
  primary:
    'bg-linear-to-r from-primary-600 to-primary-500 text-white hover:from-primary-700 hover:to-primary-600 shadow-md hover:shadow-lg focus-visible:ring-primary-500',
  secondary:
    'bg-linear-to-r from-secondary-600 to-secondary-500 text-white hover:from-secondary-700 hover:to-secondary-600 shadow-md hover:shadow-lg focus-visible:ring-secondary-500',
  outline:
    'border-2 border-primary-600 text-primary-600 hover:bg-primary-50/80 active:bg-primary-100/50 focus-visible:ring-primary-500',
  ghost:
    'text-neutral-700 hover:bg-neutral-100 hover:text-neutral-900 active:bg-neutral-200 focus-visible:ring-neutral-400',
  danger:
    'bg-linear-to-r from-error-600 to-error-500 text-white hover:from-error-700 hover:to-error-600 shadow-md hover:shadow-lg focus-visible:ring-error-500',
  subtle:
    'bg-primary-50 text-primary-700 hover:bg-primary-100 active:bg-primary-200/70 focus-visible:ring-primary-400',
};

const sizes: Record<ButtonSize, string> = {
  sm: 'px-3.5 py-1.5 text-xs sm:text-sm font-medium',
  md: 'px-5 py-2.5 text-sm sm:text-base',
  lg: 'px-6 py-3 text-base sm:text-lg',
};

export const buttonClasses = ({ variant = 'primary', size = 'md', fullWidth = false, className = '' }: {
  variant?: ButtonVariant;
  size?: ButtonSize;
  fullWidth?: boolean;
  className?: string;
}) => `${baseStyles} ${variants[variant]} ${sizes[size]} ${fullWidth ? 'w-full' : ''} ${className}`;
