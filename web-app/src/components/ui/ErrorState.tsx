import { HTMLAttributes, ReactNode, useState } from 'react';
import { AlertTriangle, RefreshCw, ChevronDown, ChevronUp } from 'lucide-react';
import Button from './Button';

export interface ErrorStateProps extends HTMLAttributes<HTMLDivElement> {
  title?: string;
  message?: string;
  error?: Error | unknown;
  onRetry?: () => void;
  retryLabel?: string;
  action?: ReactNode;
  icon?: ReactNode;
}

export default function ErrorState({
  title = 'Something went wrong',
  message = 'We encountered an error loading this information. Please try again.',
  error,
  onRetry,
  retryLabel = 'Try Again',
  action,
  icon,
  className = '',
  ...props
}: ErrorStateProps) {
  const [showDetails, setShowDetails] = useState(false);

  const errorString =
    error instanceof Error
      ? error.message
      : typeof error === 'string'
      ? error
      : error
      ? JSON.stringify(error, null, 2)
      : null;

  return (
    <div
      role="alert"
      className={`flex flex-col items-center justify-center text-center p-8 sm:p-12 max-w-md mx-auto ${className}`}
      {...props}
    >
      <div className="w-16 h-16 sm:w-20 sm:h-20 rounded-2xl bg-error-50 text-error-600 flex items-center justify-center mb-5 shadow-sm">
        {icon || <AlertTriangle className="w-8 h-8 sm:w-10 sm:h-10 stroke-[1.5]" aria-hidden="true" />}
      </div>

      <h3 className="text-xl sm:text-2xl font-bold font-['Outfit'] text-neutral-900 tracking-tight">
        {title}
      </h3>

      <p className="text-sm sm:text-base text-neutral-600 mt-2 max-w-sm leading-relaxed">
        {message}
      </p>

      <div className="mt-6 flex flex-wrap items-center justify-center gap-3">
        {onRetry && (
          <Button
            variant="primary"
            size="md"
            onClick={onRetry}
            leftIcon={<RefreshCw className="w-4 h-4" />}
          >
            {retryLabel}
          </Button>
        )}
        {action}
      </div>

      {errorString && (
        <div className="mt-6 w-full text-left">
          <button
            type="button"
            onClick={() => setShowDetails((prev) => !prev)}
            className="text-xs text-neutral-400 hover:text-neutral-600 inline-flex items-center gap-1 font-mono transition-colors mx-auto block"
          >
            {showDetails ? (
              <>
                <ChevronUp className="w-3.5 h-3.5" /> Hide error details
              </>
            ) : (
              <>
                <ChevronDown className="w-3.5 h-3.5" /> Show error details
              </>
            )}
          </button>

          {showDetails && (
            <pre className="mt-3 p-3 bg-neutral-900 text-neutral-200 rounded-xl text-xs font-mono overflow-x-auto max-h-48 border border-neutral-800">
              {errorString}
            </pre>
          )}
        </div>
      )}
    </div>
  );
}
