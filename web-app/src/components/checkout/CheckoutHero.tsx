import { Sparkles } from 'lucide-react';

/** The dark banner at the top of the checkout page. */
export default function CheckoutHero() {
  return (
    <div className="relative overflow-hidden bg-gradient-to-br from-neutral-900 via-primary-950 to-neutral-900 text-white">
      <div className="absolute -top-24 -right-24 w-80 h-80 bg-primary-600/20 rounded-full blur-3xl pointer-events-none" />
      <div className="absolute bottom-0 left-1/4 w-64 h-64 bg-accent-500/10 rounded-full blur-2xl pointer-events-none" />
      <div
        className="absolute inset-0 opacity-[0.04] pointer-events-none"
        style={{
          backgroundImage:
            'linear-gradient(rgba(255,255,255,0.5) 1px, transparent 1px), linear-gradient(90deg, rgba(255,255,255,0.5) 1px, transparent 1px)',
          backgroundSize: '48px 48px',
        }}
      />
      <div className="relative max-w-[1400px] mx-auto px-4 lg:px-8 py-10 lg:py-14">
        <div className="inline-flex items-center gap-2 px-3 py-1.5 bg-white/10 backdrop-blur-sm border border-white/10 rounded-full mb-4 shadow-sm">
          <Sparkles className="w-3.5 h-3.5 text-primary-300" />
          <span className="text-xs font-bold tracking-wider uppercase text-primary-200">Secure Checkout</span>
        </div>
        <h1 className="text-3xl sm:text-4xl md:text-5xl font-display font-bold tracking-tight text-white">Checkout</h1>
        <p className="text-primary-100/80 mt-2 font-medium">Complete your purchase securely</p>
      </div>
    </div>
  );
}
