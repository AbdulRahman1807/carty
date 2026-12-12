import { InputHTMLAttributes, forwardRef, useId, ReactNode } from 'react';

export interface InputProps extends InputHTMLAttributes<HTMLInputElement> {
  label?: string;
  error?: string;
  helperText?: string;
  leftIcon?: ReactNode;
  rightIcon?: ReactNode;
  sizeVariant?: 'sm' | 'md' | 'lg';
  fullWidth?: boolean;
}

const Input = forwardRef<HTMLInputElement, InputProps>(
  (
    {
      label,
      error,
      helperText,
      leftIcon,
      rightIcon,
      sizeVariant = 'md',
      fullWidth = true,
      className = '',
      id,
      disabled,
      required,
      ...props
    },
    ref
  ) => {
    const reactId = useId();
    const inputId = id ?? `input-${reactId}`;
    const helperId = `${inputId}-helper`;
    const errorId = `${inputId}-error`;

    const sizeClasses = {
      sm: 'px-3 py-1.5 text-xs sm:text-sm rounded-lg',
      md: 'px-4 py-2.5 text-sm sm:text-base rounded-xl',
      lg: 'px-4.5 py-3 text-base sm:text-lg rounded-xl',
    };

    const widthClass = fullWidth ? 'w-full' : '';

    return (
      <div className={`${widthClass} flex flex-col gap-1.5 text-left`}>
        {label && (
          <label
            htmlFor={inputId}
            className="block text-xs sm:text-sm font-medium text-neutral-700 tracking-wide select-none"
          >
            {label}
            {required && <span className="text-error-500 ml-1" aria-hidden="true">*</span>}
          </label>
        )}

        <div className="relative flex items-center">
          {leftIcon && (
            <div
              className="absolute left-3.5 text-neutral-400 pointer-events-none flex items-center justify-center shrink-0"
              aria-hidden="true"
            >
              {leftIcon}
            </div>
          )}

          <input
            ref={ref}
            id={inputId}
            disabled={disabled}
            required={required}
            aria-invalid={Boolean(error)}
            aria-describedby={error ? errorId : helperText ? helperId : undefined}
            className={`
              w-full border bg-white text-neutral-900 placeholder:text-neutral-400
              transition-all duration-200 focus:outline-hidden focus-visible:ring-2
              disabled:bg-neutral-100 disabled:text-neutral-400 disabled:cursor-not-allowed
              ${sizeClasses[sizeVariant]}
              ${
                error
                  ? 'border-error-500 focus-visible:ring-error-500/30 border-2'
                  : 'border-neutral-300 focus:border-primary-500 focus-visible:ring-primary-500/20'
              }
              ${leftIcon ? 'pl-10 sm:pl-11' : ''}
              ${rightIcon ? 'pr-10 sm:pr-11' : ''}
              ${className}
            `}
            {...props}
          />

          {rightIcon && (
            <div
              className="absolute right-3.5 text-neutral-400 flex items-center justify-center shrink-0"
              aria-hidden="true"
            >
              {rightIcon}
            </div>
          )}
        </div>

        {error && (
          <p id={errorId} role="alert" className="text-xs sm:text-sm text-error-600 flex items-center gap-1">
            {error}
          </p>
        )}

        {helperText && !error && (
          <p id={helperId} className="text-xs text-neutral-500">
            {helperText}
          </p>
        )}
      </div>
    );
  }
);

Input.displayName = 'Input';

export default Input;