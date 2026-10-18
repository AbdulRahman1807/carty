import { HTMLAttributes, ReactNode } from 'react';
import { CheckCircle2, AlertTriangle, AlertCircle, Info, X } from 'lucide-react';

export interface ToastProps extends Omit<HTMLAttributes<HTMLDivElement>, 'title'> {
  variant?: 'success' | 'error' | 'warning' | 'info';
  title?: ReactNode;
  description?: ReactNode;
  onClose?: () => void;
  closeAriaLabel?: string;
  action?: ReactNode;
}

export default function Toast({
  variant = 'info',
  title,
  description,
  onClose,
  closeAriaLabel = 'Dismiss alert',
  action,
  className = '',
  children,
  ...props
}: ToastProps) {
  const iconMap = {
    success: <CheckCircle2 className="w-5 h-5 text-success-600 shrink-0 mt-0.5" aria-hidden="true" />,
    error: <AlertCircle className="w-5 h-5 text-error-600 shrink-0 mt-0.5" aria-hidden="true" />,
    warning: <AlertTriangle className="w-5 h-5 text-warning-600 shrink-0 mt-0.5" aria-hidden="true" />,
    info: <Info className="w-5 h-5 text-info-600 shrink-0 mt-0.5" aria-hidden="true" />,
  };

  const variantStyles = {
    success: 'bg-success-50/90 border-success-200 text-success-900',
    error: 'bg-error-50/90 border-error-200 text-error-900',
    warning: 'bg-warning-50/90 border-warning-200 text-warning-900',
    info: 'bg-info-50/90 border-info-200 text-info-900',
  };

  return (
    <div
      role="alert"
      className={`relative flex items-start gap-3.5 p-4 rounded-xl border shadow-sm backdrop-blur-sm transition-all duration-200 ${variantStyles[variant]} ${className}`}
      {...props}
    >
      {iconMap[variant]}

      <div className="flex-1 min-w-0 flex flex-col gap-1">
        {title && (
          <h4 className="text-sm font-semibold tracking-tight leading-tight">
            {title}
          </h4>
        )}
        {description && (
          <div className="text-xs sm:text-sm opacity-90 leading-normal">
            {description}
          </div>
        )}
        {children && <div className="text-xs sm:text-sm leading-normal">{children}</div>}
        {action && <div className="mt-2">{action}</div>}
      </div>

      {onClose && (
        <button
          type="button"
          onClick={onClose}
          aria-label={closeAriaLabel}
          className="p-1 -mr-1 -mt-1 text-neutral-400 hover:text-neutral-700 hover:bg-black/5 rounded-lg transition-colors focus:outline-none focus-visible:ring-2 focus-visible:ring-primary-500 shrink-0"
        >
          <X className="w-4 h-4" />
        </button>
      )}
    </div>
  );
}
