import { HTMLAttributes, ReactNode } from 'react';
import { PackageOpen } from 'lucide-react';

export interface EmptyStateProps extends HTMLAttributes<HTMLDivElement> {
  icon?: ReactNode;
  title: string;
  description?: string;
  action?: ReactNode;
}

export default function EmptyState({
  icon,
  title,
  description,
  action,
  className = '',
  ...props
}: EmptyStateProps) {
  return (
    <div
      className={`flex flex-col items-center justify-center text-center p-8 sm:p-12 max-w-md mx-auto ${className}`}
      {...props}
    >
      <div className="w-16 h-16 sm:w-20 sm:h-20 rounded-2xl bg-primary-50 text-primary-600 flex items-center justify-center mb-5 shadow-sm">
        {icon || <PackageOpen className="w-8 h-8 sm:w-10 sm:h-10 stroke-[1.5]" aria-hidden="true" />}
      </div>

      <h3 className="text-xl sm:text-2xl font-bold font-['Outfit'] text-neutral-900 tracking-tight">
        {title}
      </h3>

      {description && (
        <p className="text-sm sm:text-base text-neutral-500 mt-2 max-w-sm leading-relaxed">
          {description}
        </p>
      )}

      {action && <div className="mt-6 flex items-center justify-center gap-3">{action}</div>}
    </div>
  );
}
