import { InputHTMLAttributes, forwardRef, useId, useEffect, useRef, useImperativeHandle } from 'react';
import { Check, Minus } from 'lucide-react';

export interface CheckboxProps extends Omit<InputHTMLAttributes<HTMLInputElement>, 'type'> {
  label?: React.ReactNode;
  helperText?: string;
  error?: string;
  indeterminate?: boolean;
}

const Checkbox = forwardRef<HTMLInputElement, CheckboxProps>(
  (
    {
      label,
      helperText,
      error,
      indeterminate = false,
      checked,
      className = '',
      id,
      disabled,
      onChange,
      ...props
    },
    ref
  ) => {
    const reactId = useId();
    const checkboxId = id ?? `checkbox-${reactId}`;
    const innerRef = useRef<HTMLInputElement>(null);

    useImperativeHandle(ref, () => innerRef.current as HTMLInputElement);

    useEffect(() => {
      if (innerRef.current) {
        innerRef.current.indeterminate = indeterminate;
      }
    }, [indeterminate]);

    const isChecked = Boolean(checked) || indeterminate;

    return (
      <div className="flex flex-col gap-1 text-left">
        <label
          htmlFor={checkboxId}
          className={`inline-flex items-start gap-3 select-none cursor-pointer ${
            disabled ? 'opacity-50 cursor-not-allowed' : ''
          }`}
        >
          <div className="relative flex items-center justify-center shrink-0 mt-0.5">
            <input
              ref={innerRef}
              type="checkbox"
              id={checkboxId}
              checked={checked}
              disabled={disabled}
              onChange={onChange}
              className="sr-only peer"
              aria-invalid={Boolean(error)}
              {...props}
            />

            <div
              className={`
                w-5 h-5 rounded-md border-2 transition-all duration-200 flex items-center justify-center
                peer-focus-visible:ring-2 peer-focus-visible:ring-primary-500 peer-focus-visible:ring-offset-2
                ${
                  error
                    ? 'border-error-500 bg-white'
                    : isChecked
                    ? 'bg-gradient-to-r from-primary-600 to-primary-500 border-primary-600 text-white shadow-sm'
                    : 'border-neutral-300 bg-white hover:border-neutral-400'
                }
                ${className}
              `}
              aria-hidden="true"
            >
              {indeterminate ? (
                <Minus className="w-3.5 h-3.5 stroke-[3] text-white" />
              ) : checked ? (
                <Check className="w-3.5 h-3.5 stroke-[3] text-white" />
              ) : null}
            </div>
          </div>

          {label && (
            <div className="flex flex-col">
              <span className="text-sm font-medium text-neutral-800 leading-tight">
                {label}
              </span>
              {helperText && !error && (
                <span className="text-xs text-neutral-500 mt-0.5 leading-normal">
                  {helperText}
                </span>
              )}
            </div>
          )}
        </label>

        {error && (
          <p role="alert" className="text-xs text-error-600 ml-8">
            {error}
          </p>
        )}
      </div>
    );
  }
);

Checkbox.displayName = 'Checkbox';

export default Checkbox;
