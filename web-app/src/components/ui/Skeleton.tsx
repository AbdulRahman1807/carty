import { HTMLAttributes } from 'react';

/* ─────────────────────────────────────────
   Skeleton – reusable shimmer loader blocks
───────────────────────────────────────── */

export interface SkeletonProps extends HTMLAttributes<HTMLDivElement> {
  variant?: 'rectangular' | 'circular' | 'rounded';
  width?: string | number;
  height?: string | number;
}

export function Skeleton({
  variant = 'rounded',
  width,
  height,
  className = '',
  style,
  ...props
}: SkeletonProps) {
  const variantStyles = {
    rectangular: 'rounded-none',
    circular: 'rounded-full',
    rounded: 'rounded-xl',
  };

  const inlineStyles = {
    ...(width !== undefined ? { width: typeof width === 'number' ? `${width}px` : width } : {}),
    ...(height !== undefined ? { height: typeof height === 'number' ? `${height}px` : height } : {}),
    ...style,
  };

  return (
    <div
      aria-hidden="true"
      className={`animate-pulse bg-neutral-200/80 ${variantStyles[variant]} ${className}`}
      style={inlineStyles}
      {...props}
    />
  );
}

export function SkeletonText({
  lines = 3,
  className = '',
}: {
  lines?: number;
  className?: string;
}) {
  return (
    <div className={`space-y-2.5 ${className}`} aria-hidden="true">
      {Array.from({ length: lines }).map((_, i) => (
        <Skeleton
          key={i}
          height={16}
          className={`h-4 ${
            i === lines - 1 && lines > 1 ? 'w-3/5' : i === 0 ? 'w-full' : 'w-4/5'
          }`}
        />
      ))}
    </div>
  );
}

export function SkeletonAvatar({
  size = 40,
  className = '',
}: {
  size?: number;
  className?: string;
}) {
  return <Skeleton variant="circular" width={size} height={size} className={className} />;
}

/* ── Product Card Skeleton ── */
export function ProductCardSkeleton() {
  return (
    <div className="bg-white rounded-2xl border border-neutral-200/80 shadow-sm overflow-hidden h-full flex flex-col">
      {/* Image Container */}
      <div className="aspect-square bg-neutral-200 animate-pulse relative" />

      {/* Content */}
      <div className="p-4 sm:p-5 flex flex-col flex-grow gap-3">
        <Skeleton className="h-5 w-3/4 rounded-lg" />
        <Skeleton className="h-4 w-1/2 rounded-lg" />
        <div className="mt-auto flex items-center justify-between gap-3 pt-3 border-t border-neutral-100">
          <Skeleton className="h-7 w-20 rounded-lg" />
          <Skeleton className="h-9 w-24 rounded-xl" />
        </div>
      </div>
    </div>
  );
}

/* ── Product Detail Skeleton ── */
export function ProductDetailSkeleton() {
  return (
    <div className="max-w-7xl mx-auto px-4 py-8">
      <Skeleton className="h-9 w-36 mb-8 rounded-xl" />

      <div className="grid md:grid-cols-2 gap-8 lg:gap-12">
        {/* Image Gallery */}
        <div className="space-y-4">
          <Skeleton className="aspect-square w-full rounded-2xl" />
          <div className="flex gap-3">
            {[0, 1, 2].map((i) => (
              <Skeleton key={i} className="w-20 h-20 rounded-xl" />
            ))}
          </div>
        </div>

        {/* Details */}
        <div className="space-y-5">
          <Skeleton className="h-10 w-3/4 rounded-lg" />
          <Skeleton className="h-8 w-32 rounded-lg" />
          <div className="flex gap-3">
            <Skeleton className="h-10 w-24 rounded-xl" />
            <Skeleton className="h-10 w-24 rounded-xl" />
          </div>
          <Skeleton className="h-4 w-full rounded" />
          <Skeleton className="h-4 w-5/6 rounded" />
          <Skeleton className="h-4 w-4/6 rounded" />
          <div className="flex gap-4 pt-4">
            <Skeleton className="h-12 flex-1 rounded-xl" />
            <Skeleton className="h-12 w-14 rounded-xl" />
          </div>
        </div>
      </div>
    </div>
  );
}

/* ── Order Row Skeleton ── */
export function OrderRowSkeleton() {
  return (
    <div className="bg-white border border-neutral-200 rounded-2xl p-5 space-y-3 shadow-sm">
      <div className="flex justify-between items-center">
        <Skeleton className="h-5 w-32 rounded" />
        <Skeleton className="h-6 w-24 rounded-full" />
      </div>
      <Skeleton className="h-4 w-48 rounded" />
      <Skeleton className="h-4 w-24 rounded" />
    </div>
  );
}

/* ── Table Row Skeleton (used by admin pages) ── */
export function TableRowSkeleton({ cols = 5 }: { cols?: number }) {
  return (
    <tr>
      {Array.from({ length: cols }).map((_, i) => (
        <td key={i} className="px-4 py-3">
          <Skeleton className="h-4 rounded" />
        </td>
      ))}
    </tr>
  );
}

/* ── Cart Item Skeleton ── */
export function CartItemSkeleton() {
  return (
    <div className="bg-white border border-neutral-200 rounded-2xl shadow-sm overflow-hidden">
      <div className="flex gap-0">
        <div className="w-28 sm:w-36 flex-shrink-0 bg-neutral-200 animate-pulse self-stretch min-h-[140px]" />
        <div className="flex-1 p-4 sm:p-5 flex flex-col justify-between">
          <div className="flex items-start justify-between gap-3">
            <div className="min-w-0 flex-1 space-y-2">
              <Skeleton className="h-5 w-3/4 rounded" />
              <Skeleton className="h-4 w-1/3 rounded" />
            </div>
            <Skeleton className="w-8 h-8 rounded-xl flex-shrink-0" />
          </div>
          <div className="flex items-center justify-between mt-4">
            <Skeleton className="h-9 w-28 rounded-xl" />
            <Skeleton className="h-7 w-20 rounded" />
          </div>
        </div>
      </div>
    </div>
  );
}

export default Skeleton;
