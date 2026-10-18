import { InputHTMLAttributes, forwardRef, useId, createContext, useContext } from 'react';

// Context for RadioGroup
interface RadioGroupContextType {
  name: string;
  value?: string | number;
  onChange?: (value: string) => void;
  disabled?: boolean;
}

const RadioGroupContext = createContext<RadioGroupContextType | null>(null);

export interface RadioGroupProps {
  name: string;
  value?: string | number;
  onChange?: (value: string) => void;
  label?: string;
  error?: string;
  disabled?: boolean;
  children: React.ReactNode;
  className?: string;
}

export function RadioGroup({
  name,
  value,
  onChange,
  label,
  error,
  disabled,
  children,
  className = '',
}: RadioGroupProps) {
  const groupId = useId();

  return (
    <RadioGroupContext.Provider value={{ name, value, onChange, disabled }}>
      <fieldset className={`flex flex-col gap-2 ${className}`}>
        {label && (
          <legend className="text-sm font-semibold text-neutral-800 mb-1">
            {label}
          </legend>
        )}
        <div className="flex flex-col gap-2.5">{children}</div>
        {error && (
          <p id={`${groupId}-error`} role="alert" className="text-xs text-error-600 mt-1">
            {error}
          </p>
        )}
      </fieldset>
    </RadioGroupContext.Provider>
  );
}

export interface RadioProps extends Omit<InputHTMLAttributes<HTMLInputElement>, 'type'> {
  label?: React.ReactNode;
  description?: string;
}

const Radio = forwardRef<HTMLInputElement, RadioProps>(
  (
    {
      label,
      description,
      id,
      value,
      checked: controlledChecked,
      disabled: localDisabled,
      className = '',
      onChange,
      ...props
    },
    ref
  ) => {
    const reactId = useId();
    const radioId = id ?? `radio-${reactId}`;
    const group = useContext(RadioGroupContext);

    const name = group?.name ?? props.name;
    const isChecked = group ? group.value === value : controlledChecked;
    const isDisabled = group?.disabled || localDisabled;

    const handleChange = (e: React.ChangeEvent<HTMLInputElement>) => {
      onChange?.(e);
      if (group?.onChange && e.target.value) {
        group.onChange(e.target.value);
      }
    };

    return (
      <label
        htmlFor={radioId}
        className={`inline-flex items-start gap-3 select-none cursor-pointer ${
          isDisabled ? 'opacity-50 cursor-not-allowed' : ''
        }`}
      >
        <div className="relative flex items-center justify-center shrink-0 mt-0.5">
          <input
            ref={ref}
            type="radio"
            id={radioId}
            name={name}
            value={value}
            checked={isChecked}
            disabled={isDisabled}
            onChange={handleChange}
            className="sr-only peer"
            {...props}
          />

          <div
            className={`
              w-5 h-5 rounded-full border-2 transition-all duration-200 flex items-center justify-center bg-white
              peer-focus-visible:ring-2 peer-focus-visible:ring-primary-500 peer-focus-visible:ring-offset-2
              ${
                isChecked
                  ? 'border-primary-600 shadow-sm'
                  : 'border-neutral-300 hover:border-neutral-400'
              }
              ${className}
            `}
            aria-hidden="true"
          >
            {isChecked && (
              <span className="w-2.5 h-2.5 rounded-full bg-gradient-to-r from-primary-600 to-primary-500 animate-scale-in" />
            )}
          </div>
        </div>

        {label && (
          <div className="flex flex-col">
            <span className="text-sm font-medium text-neutral-800 leading-tight">
              {label}
            </span>
            {description && (
              <span className="text-xs text-neutral-500 mt-0.5 leading-normal">
                {description}
              </span>
            )}
          </div>
        )}
      </label>
    );
  }
);

Radio.displayName = 'Radio';

export default Radio;
