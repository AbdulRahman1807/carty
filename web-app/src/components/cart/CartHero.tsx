import { ShoppingBag } from 'lucide-react';
import { CartItemSkeleton } from '../ui/Skeleton';

/** The cart page's header, with how many items and their subtotal when the cart has them. */
export default function CartHero({ subtitle }: { subtitle: string }) {
  return (
    <section className="relative overflow-hidden bg-gradient-to-br from-neutral-900 via-primary-950 to-neutral-900 text-white">
      <div className="absolute -top-24 -right-24 w-96 h-96 bg-primary-600/20 rounded-full blur-3xl pointer-events-none" />
      <div className="absolute bottom-0 left-1/4 w-64 h-64 bg-accent-500/10 rounded-full blur-2xl pointer-events-none" />
      <div
        className="absolute inset-0 opacity-[0.04] pointer-events-none"
        style={{
          backgroundImage:
            'linear-gradient(rgba(255,255,255,0.5) 1px, transparent 1px), linear-gradient(90deg, rgba(255,255,255,0.5) 1px, transparent 1px)',
          backgroundSize: '48px 48px',
        }}
      />
      <div className="relative max-w-[1400px] mx-auto px-6 lg:px-8 py-16">
        <div className="inline-flex items-center gap-2 px-4 py-2 bg-white/10 backdrop-blur-md border border-white/10 rounded-full mb-6 shadow-lg shadow-black/10">
          <ShoppingBag className="w-4 h-4 text-primary-300" />
          <span className="text-xs font-bold tracking-widest uppercase text-primary-100">Your Cart</span>
        </div>
        <h1 className="text-4xl sm:text-5xl lg:text-6xl font-display font-bold tracking-tight leading-tight mb-4 drop-shadow-sm text-white">
          Shopping Cart
        </h1>
        <p className="text-primary-100/80 mt-2 text-lg font-medium max-w-xl">
          {subtitle}
        </p>
      </div>
    </section>
  );
}

/** The cart page while the cart loads. */
export function CartLoading() {
  return (
    <div className="min-h-screen bg-gray-50">
      <section className="relative overflow-hidden bg-gradient-to-br from-neutral-900 via-primary-950 to-neutral-900 text-white">
        <div className="absolute -top-24 -right-24 w-96 h-96 bg-primary-600/20 rounded-full blur-3xl pointer-events-none" />
        <div className="relative max-w-[1400px] mx-auto px-6 lg:px-8 py-16">
          <div className="inline-flex items-center gap-2 px-4 py-2 bg-white/10 backdrop-blur-md border border-white/10 rounded-full mb-6 shadow-lg shadow-black/10">
            <ShoppingBag className="w-4 h-4 text-primary-300" />
            <span className="text-xs font-bold tracking-widest uppercase text-primary-100">Your Cart</span>
          </div>
          <h1 className="text-4xl sm:text-5xl lg:text-6xl font-display font-bold tracking-tight leading-tight mb-4 drop-shadow-sm text-white">
            Shopping Cart
          </h1>
        </div>
      </section>

      <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8 py-12 grid lg:grid-cols-12 gap-8">
        <div className="lg:col-span-8 space-y-4">
          {[0, 1, 2].map(i => (
            <CartItemSkeleton key={i} />
          ))}
        </div>

        <div className="lg:col-span-4 bg-white border border-neutral-100 shadow-xl shadow-neutral-200/40 rounded-3xl h-80 animate-pulse" />
      </div>
    </div>
  );
}
