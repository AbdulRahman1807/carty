import { SelectHTMLAttributes, forwardRef, useId, ReactNode } from 'react';
import { ChevronDown } from 'lucide-react';

export interface SelectOption {
  value: string | number;
  label: string;
  disabled?: boolean;
}

export interface SelectProps extends SelectHTMLAttributes<HTMLSelectElement> {
  label?: string;
  error?: string;
  helperText?: string;
  options?: SelectOption[];
  placeholder?: string;
  leftIcon?: ReactNode;
  sizeVariant?: 'sm' | 'md' | 'lg';
  fullWidth?: boolean;
}

const Select = forwardRef<HTMLSelectElement, SelectProps>(
  (
    {
      label,
      error,
      helperText,
      options = [],
      placeholder,
      leftIcon,
      sizeVariant = 'md',
      fullWidth = true,
      className = '',
      id,
      disabled,
      required,
      children,
      ...props
    },
    ref
  ) => {
    const reactId = useId();
    const selectId = id ?? `select-${reactId}`;
    const helperId = `${selectId}-helper`;
    const errorId = `${selectId}-error`;

    const sizeClasses = {
      sm: 'px-3 py-1.5 text-xs sm:text-sm rounded-lg pr-8',
      md: 'px-4 py-2.5 text-sm sm:text-base rounded-xl pr-10',
      lg: 'px-4.5 py-3 text-base sm:text-lg rounded-xl pr-12',
    };

    const widthClass = fullWidth ? 'w-full' : '';

    return (
      <div className={`${widthClass} flex flex-col gap-1.5 text-left`}>
        {label && (
          <label
            htmlFor={selectId}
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

          <select
            ref={ref}
            id={selectId}
            disabled={disabled}
            required={required}
            aria-invalid={Boolean(error)}
            aria-describedby={error ? errorId : helperText ? helperId : undefined}
            className={`
              w-full appearance-none border bg-white text-neutral-900 cursor-pointer
              transition-all duration-200 focus:outline-none focus-visible:ring-2
              disabled:bg-neutral-100 disabled:text-neutral-400 disabled:cursor-not-allowed
              ${sizeClasses[sizeVariant]}
              ${
                error
                  ? 'border-error-500 focus-visible:ring-error-500/30 border-2'
                  : 'border-neutral-300 focus:border-primary-500 focus-visible:ring-primary-500/20'
              }
              ${leftIcon ? 'pl-10 sm:pl-11' : ''}
              ${className}
            `}
            {...props}
          >
            {placeholder && (
              <option value="" disabled>
                {placeholder}
              </option>
            )}
            {options.length > 0
              ? options.map((opt) => (
                  <option key={opt.value} value={opt.value} disabled={opt.disabled}>
                    {opt.label}
                  </option>
                ))
              : children}
          </select>

          <div
            className="absolute right-3.5 pointer-events-none text-neutral-400 flex items-center justify-center shrink-0"
            aria-hidden="true"
          >
            <ChevronDown className="w-4 h-4 sm:w-5 sm:h-5" />
          </div>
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

Select.displayName = 'Select';

export default Select;
