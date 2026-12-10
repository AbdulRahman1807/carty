import { Link } from 'react-router';
import { ArrowRight, ShoppingBag } from 'lucide-react';
import { ROUTES } from '../../config/routes.constants';

/** An empty cart, pointing to the shop. */
export default function EmptyCart() {
  return (
    <div className="text-center max-w-md w-full bg-white p-12 rounded-3xl border border-neutral-100 shadow-xl shadow-neutral-200/40 animate-in fade-in slide-in-from-bottom-8 duration-500">
      <div className="w-24 h-24 bg-primary-50 rounded-full flex items-center justify-center mx-auto mb-8 shadow-inner">
        <ShoppingBag className="w-12 h-12 text-primary-400" />
      </div>

      <h2 className="text-3xl font-display font-bold text-neutral-900 mb-3">
        Your cart is empty
      </h2>

      <p className="text-neutral-500 mb-10 text-lg">
        Looks like you haven't made your choice yet.
      </p>

      <Link to={ROUTES.PRODUCTS} className="block">
        <button className="w-full py-4 px-6 bg-gradient-to-r from-primary-600 to-accent-600 hover:from-primary-500 hover:to-accent-500 text-white font-bold rounded-2xl shadow-lg shadow-primary-500/25 transition-all duration-300 hover:-translate-y-0.5 flex justify-center items-center gap-2">
          Start Shopping
          <ArrowRight className="w-5 h-5" />
        </button>
      </Link>
    </div>
  );
}
