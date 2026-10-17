import { Link } from 'react-router-dom';
import { Home, ShoppingBag, ArrowLeft, Search } from 'lucide-react';
import { ROUTES } from '../config/routes.constants';

export default function NotFound() {
  return (
    <div className="min-h-[70vh] flex items-center justify-center px-4 py-16 bg-neutral-50 dark:bg-neutral-900 transition-colors">
      <div className="max-w-xl w-full text-center">
        {/* Subtle Decorative Badge */}
        <div className="inline-flex items-center gap-2 px-3.5 py-1.5 rounded-full bg-indigo-50 dark:bg-indigo-950/60 border border-indigo-200 dark:border-indigo-800 text-indigo-700 dark:text-indigo-300 text-xs font-semibold uppercase tracking-wider mb-6">
          <Search className="w-3.5 h-3.5" />
          Error 404
        </div>

        {/* Big Stylized 404 Heading */}
        <h1 className="text-7xl sm:text-8xl font-black tracking-tight text-neutral-900 dark:text-white mb-4">
          4<span className="text-indigo-600 dark:text-indigo-400">0</span>4
        </h1>

        <h2 className="text-2xl sm:text-3xl font-bold text-neutral-900 dark:text-white mb-3">
          Page Not Found
        </h2>

        <p className="text-neutral-600 dark:text-neutral-400 text-base max-w-md mx-auto mb-8 leading-relaxed">
          The page or product you requested couldn't be found. It may have been moved, renamed,
          or no longer exists in our catalog.
        </p>

        {/* Action Buttons */}
        <div className="flex flex-col sm:flex-row items-center justify-center gap-3">
          <Link
            to="/"
            className="w-full sm:w-auto inline-flex items-center justify-center gap-2 px-6 py-3 rounded-xl bg-indigo-600 hover:bg-indigo-500 text-white font-semibold text-sm transition-all shadow-sm shadow-indigo-200 dark:shadow-none"
          >
            <Home className="w-4 h-4" />
            Back to Home
          </Link>

          <Link
            to={ROUTES.PRODUCTS}
            className="w-full sm:w-auto inline-flex items-center justify-center gap-2 px-6 py-3 rounded-xl bg-white dark:bg-neutral-800 hover:bg-neutral-100 dark:hover:bg-neutral-700 text-neutral-800 dark:text-neutral-200 font-semibold text-sm transition-colors border border-neutral-300 dark:border-neutral-700"
          >
            <ShoppingBag className="w-4 h-4" />
            Browse Products
          </Link>

          <button
            type="button"
            onClick={() => window.history.back()}
            className="w-full sm:w-auto inline-flex items-center justify-center gap-2 px-5 py-3 rounded-xl text-neutral-600 dark:text-neutral-400 hover:text-neutral-900 dark:hover:text-white text-sm font-medium transition-colors"
          >
            <ArrowLeft className="w-4 h-4" />
            Go Back
          </button>
        </div>
      </div>
    </div>
  );
}
