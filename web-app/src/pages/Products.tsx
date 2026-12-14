import { useState, useEffect, useMemo, useRef } from 'react';
import { useLocation, useNavigate, useNavigation } from 'react-router';
import {
  SlidersHorizontal, X, Search, Tag, Sparkles, Check
} from 'lucide-react';
import ProductCard from '../components/ProductCard';
import ProductPager from '../components/ProductPager';
import ListingFilterControls from '../components/products/ListingFilterControls';
import { changedQuery, hasListingFilters, listingFilters, pickedCount, type FieldFacet, type ListingFilters } from '../lib/listing';
import type { Product } from '../types/product';
import type { Category } from '../api/category';
import type { Page } from '../api/content';
import { getCategoryRoute, ROUTES } from '../config/routes.constants';
import { useModalDialog } from '../hooks/useModalDialog';

/** How long typing in the search box waits before the results reload. */
const SEARCH_DELAY_MS = 350;

const SORT_OPTIONS: { value: string; label: string }[] = [
  { value: 'newest', label: 'Newest' },
  { value: 'best_selling', label: 'Best selling' },
  { value: 'rating', label: 'Top rated' },
  { value: 'price_asc', label: 'Price: Low to High' },
  { value: 'price_desc', label: 'Price: High to Low' },
  { value: 'name_asc', label: 'Name: A to Z' },
];

type FilterSidebarProps = {
  categories: Category[];
  /** Slugs of the selected categories. */
  selectedCategories: string[];
  toggleCategory: (slug: string) => void;
  searchQuery: string;
  setSearchQuery: (v: string) => void;
  filters: ListingFilters;
  facets: FieldFacet[];
  changeFilters: (changes: Record<string, string | string[] | null>) => void;
  hasActiveFilters: boolean;
  clearAll: () => void;
  className?: string; // Add className to allow overriding styles (e.g., borders on mobile)
};

function FilterSidebar({
  categories,
  selectedCategories,
  toggleCategory,
  searchQuery,
  setSearchQuery,
  filters,
  facets,
  changeFilters,
  hasActiveFilters,
  clearAll,
  className = "bg-white rounded-2xl border border-neutral-200/60 shadow-lg shadow-neutral-200/30 overflow-hidden flex flex-col sticky top-24"
}: FilterSidebarProps) {
  const categoryListRef = useRef<HTMLDivElement | null>(null);

  const orderedCategories = useMemo(() => {
    const normalizedSearch = searchQuery.trim().toLowerCase();

    if (!normalizedSearch) {
      return categories;
    }

    const getRank = (categoryName: string) => {
      const normalizedName = categoryName.toLowerCase();

      if (normalizedName === normalizedSearch) return 0;
      if (normalizedName.startsWith(normalizedSearch)) return 1;
      if (normalizedName.includes(normalizedSearch)) return 2;
      return 3;
    };

    return [...categories].sort((a, b) => {
      const rankDiff = getRank(a.name) - getRank(b.name);
      if (rankDiff !== 0) return rankDiff;

      const selectedDiff =
        Number(selectedCategories.includes(b.slug)) - Number(selectedCategories.includes(a.slug));
      if (selectedDiff !== 0) return selectedDiff;

      return a.name.localeCompare(b.name);
    });
  }, [categories, searchQuery, selectedCategories]);

  useEffect(() => {
    categoryListRef.current?.scrollTo({ top: 0, behavior: 'smooth' });
  }, [searchQuery]);

  return (
    <div className={className}>
      <div className="p-5 border-b border-neutral-100 bg-neutral-50/50">
        <div className="flex items-center justify-between mb-2">
          <div className="flex items-center gap-3">
            <div className="w-9 h-9 rounded-xl bg-primary-50 flex items-center justify-center text-primary-600">
              <SlidersHorizontal className="w-4 h-4" />
            </div>
            <h2 className="text-base font-display font-bold text-neutral-900">Filters</h2>
          </div>
          {hasActiveFilters && (
            <button
              onClick={clearAll}
              className="text-xs font-bold text-primary-600 bg-primary-50 px-3 py-1 rounded-full hover:bg-primary-100 transition-colors"
            >
              Clear
            </button>
          )}
        </div>
      </div>

      <div className="p-5 border-b border-neutral-100">
        <div className="relative group">
          <Search className="absolute left-3.5 top-1/2 -translate-y-1/2 w-4 h-4 text-neutral-400 group-focus-within:text-primary-500 transition-colors" />
          <input
            type="text"
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            placeholder="Search products..."
            className="w-full h-10 pl-10 pr-9 text-sm bg-neutral-50 border border-transparent rounded-xl
                       focus:bg-white focus:outline-hidden focus:border-primary-200 focus:ring-4 focus:ring-primary-500/10
                       placeholder:text-neutral-400 transition-all duration-300 font-medium text-neutral-900"
          />
          {searchQuery && (
            <button aria-label="Clear search"
              onClick={() => setSearchQuery('')}
              className="absolute right-3 top-1/2 -translate-y-1/2 p-1 bg-neutral-200 hover:bg-neutral-300 rounded-full transition-colors"
            >
              <X className="w-3 h-3 text-neutral-600" />
            </button>
          )}
        </div>
      </div>

      <ListingFilterControls filters={filters} facets={facets} onChange={changeFilters} />

      <div className="p-5 flex-1">
        <p className="text-xs font-bold uppercase tracking-wider text-neutral-500 mb-4 flex items-center gap-2">
          <Tag className="w-3.5 h-3.5" /> Categories
        </p>

        <div ref={categoryListRef} className="space-y-3 max-h-[400px] overflow-y-auto pr-2 custom-scrollbar">
          {orderedCategories.map(cat => {
            const isSelected = selectedCategories.includes(cat.slug);
            return (
              <button
                key={cat.id}
                onClick={() => toggleCategory(cat.slug)}
                className="w-full flex items-center gap-3 cursor-pointer group text-left"
              >
                <div className={`w-5 h-5 rounded border flex items-center justify-center transition-all duration-200 ${isSelected
                    ? 'bg-primary-600 border-primary-600 shadow-xs shadow-primary-500/30 text-white'
                    : 'border-neutral-300 bg-white group-hover:border-primary-400 text-transparent'
                  }`}>
                  <Check className={`w-3.5 h-3.5 ${isSelected ? 'opacity-100 scale-100' : 'opacity-0 scale-50'} transition-all duration-200`} />
                </div>
                <span className={`text-sm select-none transition-colors ${isSelected ? 'font-semibold text-neutral-900' : 'text-neutral-600 group-hover:text-neutral-900'}`}>
                  {cat.name}
                </span>
              </button>
            );
          })}
        </div>
      </div>
    </div>
  );
}

interface ProductListingProps {
  /** One page of products, loaded on the server (routes/products.tsx, routes/category.tsx). */
  products: Page<Product>;
  /** Active categories, for the filter list. */
  categories: Category[];
  /** On /categories/:slug, the category this page is about. */
  category?: Category | null;
  /** Product fields to filter by, their values counted among the other filters. */
  facets?: FieldFacet[];
}

/**
 * The product listing: /products (search, sort, price and stock filters, several categories) and /categories/:slug.
 * Filters live in the URL, so every filtered page is a real address the server renders, and
 * the API does the filtering and paging (not the browser).
 */
export default function Products({ products: page, categories, category = null, facets = [] }: ProductListingProps) {
  const [showMobileFilters, setShowMobileFilters] = useState(false);
  const location = useLocation();
  const navigate = useNavigate();
  const loading = useNavigation().state === 'loading';

  const query = useMemo(() => new URLSearchParams(location.search), [location.search]);
  const selectedCategories = useMemo(() => {
    const slugs = (query.get('categories') ?? '').split(',').filter(Boolean);
    return category ? Array.from(new Set([category.slug, ...slugs])) : slugs;
  }, [query, category]);
  const searchParam = query.get('search') ?? '';
  const sortParam = query.get('sort') || 'newest';

  // The search box keeps its own text while typing; the URL (and results) follow after a pause.
  // The URL's search replaces what is typed only when something else changed it (a link, Clear
  // all, Back): results for an earlier search arriving while the shopper types on must not.
  const [searchText, setSearchText] = useState(searchParam);
  const submittedSearch = useRef(searchParam);
  useEffect(() => {
    if (searchParam === submittedSearch.current) return;
    submittedSearch.current = searchParam;
    setSearchText(searchParam);
  }, [searchParam]);

  const products = page.data;
  const totalCount = page.meta.total_count;
  const filters = useMemo(() => listingFilters(query), [query]);
  const hasActiveFilters = selectedCategories.length > 0 || searchParam !== '' || hasListingFilters(filters);
  // What the mobile "Show Filters" button counts: each category, the price range and availability.
  const filterCount = selectedCategories.length + Number(filters.minPrice !== null || filters.maxPrice !== null) + Number(filters.inStock) + Number(filters.topRated) + pickedCount(filters.specs);
  const selectedNames = selectedCategories.map((slug) => categories.find((c) => c.slug === slug)?.name ?? slug);

  /** Same page (or /products), with these query parameters changed; always back to page 1. */
  const go = (changes: Record<string, string | string[] | null>, pathname = location.pathname, replace = false) => {
    const qs = changedQuery(location.search, changes).toString();
    navigate(`${pathname}${qs ? `?${qs}` : ''}`, { replace, preventScrollReset: replace });
  };

  const clearAll = () => navigate(ROUTES.PRODUCTS);

  const toggleCategory = (slug: string) => {
    const next = selectedCategories.includes(slug)
      ? selectedCategories.filter((s) => s !== slug)
      : [...selectedCategories, slug];
    // One category has its own page; several are a filter on /products.
    if (next.length === 1) {
      const params = new URLSearchParams(location.search);
      params.delete('categories');
      params.delete('page');
      const qs = params.toString();
      navigate(`${getCategoryRoute(next[0])}${qs ? `?${qs}` : ''}`);
    } else {
      go({ categories: next.length ? next.join(',') : null }, ROUTES.PRODUCTS);
    }
  };

  const handleSortChange = (newSort: string) => go({ sort: newSort === 'newest' ? null : newSort });

  useEffect(() => {
    const search = searchText.trim();
    if (search === submittedSearch.current) return;
    const timer = window.setTimeout(() => {
      submittedSearch.current = search;
      go({ search: search || null }, location.pathname, true);
    }, SEARCH_DELAY_MS);
    return () => window.clearTimeout(timer);
    // go reads the current location, so a filter changed while waiting restarts the timer rather
    // than being overwritten by it.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [searchText, location.pathname, location.search]);

  const filtersRef = useModalDialog<HTMLDivElement>(showMobileFilters, () => setShowMobileFilters(false));

  // The drawer is for small screens only: close it if the window grows while it is open.
  useEffect(() => {
    if (!showMobileFilters) return;
    const wide = window.matchMedia('(min-width: 1024px)');
    const closeWhenWide = () => { if (wide.matches) setShowMobileFilters(false); };
    wide.addEventListener('change', closeWhenWide);
    return () => wide.removeEventListener('change', closeWhenWide);
  }, [showMobileFilters]);

  const SidebarProps = {
    categories,
    selectedCategories,
    toggleCategory,
    searchQuery: searchText,
    setSearchQuery: setSearchText,
    filters,
    facets,
    changeFilters: go,
    hasActiveFilters,
    clearAll
  };

  const heading = category ? category.name : searchParam ? `Results for "${searchParam}"` : 'All Products';

  return (
    <div className="min-h-screen bg-gray-50">
      {/* ── Hero Header ── */}
      <section className="relative overflow-hidden bg-linear-to-br from-neutral-900 via-primary-950 to-neutral-900 text-white">
        <div className="absolute -top-24 -right-24 w-96 h-96 bg-primary-600/20 rounded-full blur-3xl pointer-events-none" />
        <div className="absolute bottom-0 left-1/4 w-64 h-64 bg-accent-500/10 rounded-full blur-2xl pointer-events-none" />
        <div className="relative max-w-[1400px] mx-auto px-4 lg:px-8 py-10 lg:py-16">
          <div className="inline-flex items-center gap-2 px-4 py-2 bg-white/10 backdrop-blur-md border border-white/10 rounded-full mb-6 shadow-lg shadow-black/10">
            <Sparkles className="w-4 h-4 text-primary-300" />
            <span className="text-xs font-bold tracking-widest uppercase text-primary-100">{category ? 'Category' : 'Shop'}</span>
          </div>
          <h1 className="text-3xl sm:text-5xl lg:text-6xl font-display font-bold tracking-tight leading-tight mb-4 drop-shadow-xs text-white">
            {heading}
          </h1>
          <p className="text-primary-100/80 mt-2 text-lg font-medium max-w-xl">
            {totalCount} {totalCount === 1 ? 'product' : 'products'}
          </p>
          {!category && selectedNames.length > 0 && (
            <div className="flex flex-wrap gap-2 mt-4">
              {selectedNames.map(name => (
                <span key={name} className="inline-flex items-center px-3 py-1 rounded-full bg-white/10 text-white text-sm border border-white/20">
                  {name}
                </span>
              ))}
            </div>
          )}
        </div>
      </section>

      {/* ── Content ── */}
      <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8 py-8">
        {/* Mobile Filter Toggle */}
        <div className="flex items-center justify-between lg:hidden mb-6">
          <button
            onClick={() => setShowMobileFilters(true)}
            className="flex items-center gap-2 px-5 py-2.5 bg-white border border-neutral-200 rounded-xl shadow-xs text-sm font-bold text-neutral-800 hover:bg-neutral-50 active:scale-95 transition-all"
          >
            <SlidersHorizontal className="w-4 h-4" />
            Show Filters
            {filterCount > 0 && (
              <span className="w-5 h-5 flex items-center justify-center bg-primary-600 text-white rounded-full text-[11px] font-bold ml-1">
                {filterCount}
              </span>
            )}
          </button>
          <span className="text-sm font-medium text-neutral-500">
            {totalCount} Products
          </span>
        </div>

        <div className="flex flex-col lg:flex-row gap-8">
          {/* Desktop Sidebar */}
          {/* Scrolls by itself when the filters are taller than the screen, as it stays in view. */}
          <aside className="hidden lg:block w-72 shrink-0 sticky top-24 self-start max-h-[calc(100vh-7rem)] overflow-y-auto">
            <FilterSidebar {...SidebarProps} />
          </aside>

          {/* Grid */}
          <div className="flex-1 min-w-0">
            {/* Sorting and Count Bar */}
            <div className="flex flex-wrap items-center justify-between gap-4 mb-6 bg-white p-4 rounded-2xl border border-neutral-100 shadow-xs">
              <span className="text-sm font-semibold text-neutral-600">
                Showing <span className="font-bold text-neutral-900">{products.length}</span> of {totalCount} {totalCount === 1 ? 'product' : 'products'}
              </span>
              <div className="flex items-center gap-2.5">
                <label htmlFor="product-sort" className="text-xs font-bold text-neutral-500 uppercase tracking-wider">
                  Sort:
                </label>
                <select
                  id="product-sort"
                  value={sortParam}
                  onChange={(e) => handleSortChange(e.target.value)}
                  className="text-xs sm:text-sm font-semibold text-neutral-800 bg-neutral-50 border border-neutral-200 rounded-xl px-3 py-2 focus:outline-hidden focus:ring-2 focus:ring-primary-500 hover:bg-neutral-100 transition-colors cursor-pointer"
                >
                  {SORT_OPTIONS.map((option) => (
                    <option key={option.value} value={option.value}>{option.label}</option>
                  ))}
                </select>
              </div>
            </div>

            {products.length === 0 ? (
              <div className="flex flex-col items-center justify-center py-32 text-center bg-white rounded-2xl border border-neutral-100 shadow-xs">
                <div className="w-20 h-20 bg-primary-50 rounded-full flex items-center justify-center mb-6">
                  <Tag className="w-8 h-8 text-primary-400" />
                </div>
                <h2 className="text-2xl font-bold text-neutral-900 mb-2">No products found</h2>
                <p className="text-neutral-500 max-w-sm mb-8">We couldn't find anything matching your search criteria. Try adjusting your filters.</p>
                {hasActiveFilters && (
                  <button
                    onClick={clearAll}
                    className="px-8 py-3 bg-linear-to-r from-primary-600 to-accent-600 hover:from-primary-500 hover:to-accent-500 text-white font-bold rounded-xl shadow-lg shadow-primary-500/25 transition-all duration-300 hover:-translate-y-0.5"
                  >
                    Clear all filters
                  </button>
                )}
              </div>
            ) : (
              <div className={`grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 2xl:grid-cols-5 gap-4 sm:gap-6 transition-opacity ${loading ? 'opacity-60' : ''}`} aria-busy={loading}>
                {products.map(product => (
                  <ProductCard key={product.id} product={product} />
                ))}
              </div>
            )}

            <ProductPager page={page.meta.current_page} totalPages={page.meta.total_pages} />
          </div>
        </div>
      </div>

      {/* Mobile Sidebar Overlay */}
      {showMobileFilters && (
        <div data-modal-layer className="fixed inset-0 z-50 flex lg:hidden">
          <div
            className="fixed inset-0 bg-neutral-900/60 backdrop-blur-xs transition-opacity"
            onClick={() => setShowMobileFilters(false)}
          />
          <div ref={filtersRef} tabIndex={-1} role="dialog" aria-modal="true" aria-label="Filters" className="relative mr-auto flex h-full w-full max-w-[280px] flex-col bg-neutral-50 shadow-2xl overflow-hidden animate-in slide-in-from-left duration-300">
            <div className="flex items-center justify-between px-5 pt-6 pb-4 border-b border-neutral-200">
              <h2 className="text-lg font-bold text-neutral-900 flex items-center gap-2">
                <SlidersHorizontal className="w-5 h-5 text-primary-600" />
                Filters
              </h2>
              <button
                onClick={() => setShowMobileFilters(false)}
                aria-label="Close filters"
                className="p-2 bg-neutral-200 hover:bg-neutral-300 rounded-full transition-colors"
              >
                <X className="w-4 h-4 text-neutral-700" />
              </button>
            </div>
            <div className="flex-1 overflow-y-auto w-full">
              <FilterSidebar
                {...SidebarProps}
                className="flex flex-col h-full bg-white"
              />
            </div>
            <div className="p-4 border-t border-neutral-200 bg-white shadow-[0_-10px_30px_rgba(0,0,0,0.05)]">
              <button
                onClick={() => setShowMobileFilters(false)}
                className="w-full px-4 py-3 bg-neutral-900 text-white font-bold rounded-xl shadow-md active:scale-95 transition-all text-sm"
              >
                Show {totalCount} {totalCount === 1 ? 'product' : 'products'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
