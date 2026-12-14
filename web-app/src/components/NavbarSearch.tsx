import { Search } from 'lucide-react';
import { Link, useNavigate } from 'react-router';
import { useEffect, useRef, useState } from 'react';
import { ROUTES, getProductRoute } from '../config/routes.constants';
import { NAVBAR } from '../config/ui.config';
import { formatMoney, toPaise } from '../lib/money';
import { productService, type ProductSuggestion } from '../services/productService';

const MIN_LENGTH = 2;
const TYPING_PAUSE_MS = 250;
const MAX_SUGGESTIONS = 6;

const searchRoute = (term: string) => `${ROUTES.PRODUCTS}?search=${encodeURIComponent(term)}`;

const priceLabel = ({ min_price, max_price }: ProductSuggestion) => {
  if (min_price === null) return '';
  return max_price !== null && toPaise(max_price) !== toPaise(min_price)
    ? `From ${formatMoney(min_price)}`
    : formatMoney(min_price);
};

/** The navbar's search box: products matching what is typed are suggested; Enter searches for it. */
export default function NavbarSearch({ id }: { id: string }) {
  const navigate = useNavigate();
  const [query, setQuery] = useState('');
  const [suggestions, setSuggestions] = useState<ProductSuggestion[]>([]);
  const [isOpen, setIsOpen] = useState(false);
  const [highlighted, setHighlighted] = useState(-1);
  const box = useRef<HTMLDivElement>(null);

  const term = query.trim();
  const shown = term.length >= MIN_LENGTH ? suggestions : [];
  const listId = `${id}-suggestions`;

  // Suggestions are asked for once the typing pauses; an answer to an earlier word is ignored.
  useEffect(() => {
    if (term.length < MIN_LENGTH) return;
    let current = true;
    const timer = setTimeout(() => {
      productService
        .autocomplete(term, MAX_SUGGESTIONS)
        .then((response) => {
          if (!current) return;
          setSuggestions(response.data ?? []);
          setHighlighted(-1);
        })
        .catch(() => {
          if (current) setSuggestions([]);
        });
    }, TYPING_PAUSE_MS);
    return () => {
      current = false;
      clearTimeout(timer);
    };
  }, [term]);

  useEffect(() => {
    const closeOnOutsideClick = (event: MouseEvent) => {
      if (box.current && !box.current.contains(event.target as Node)) setIsOpen(false);
    };
    document.addEventListener('mousedown', closeOnOutsideClick);
    return () => document.removeEventListener('mousedown', closeOnOutsideClick);
  }, []);

  const done = () => {
    setIsOpen(false);
    setQuery('');
    setSuggestions([]);
    setHighlighted(-1);
  };

  const onKeyDown = (event: React.KeyboardEvent<HTMLInputElement>) => {
    if (event.key === 'Escape') {
      setIsOpen(false);
    } else if (event.key === 'ArrowDown' && shown.length > 0) {
      event.preventDefault();
      setIsOpen(true);
      setHighlighted((index) => (index + 1) % shown.length);
    } else if (event.key === 'ArrowUp' && shown.length > 0) {
      event.preventDefault();
      setIsOpen(true);
      setHighlighted((index) => (index <= 0 ? shown.length - 1 : index - 1));
    } else if (event.key === 'Enter' && term) {
      const picked = isOpen ? shown[highlighted] : undefined;
      navigate(picked ? getProductRoute(picked.slug) : searchRoute(term));
      done();
    }
  };

  const listing = isOpen && shown.length > 0;

  return (
    <div ref={box} className="relative w-full">
      <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-5 h-5 text-neutral-400" />
      <input
        type="text"
        role="combobox"
        aria-label={NAVBAR.searchPlaceholder}
        aria-expanded={listing}
        aria-controls={listId}
        aria-autocomplete="list"
        aria-activedescendant={listing && highlighted >= 0 ? `${id}-suggestion-${highlighted}` : undefined}
        autoComplete="off"
        placeholder={NAVBAR.searchPlaceholder}
        value={query}
        onChange={(event) => {
          setQuery(event.target.value);
          // Enter searches for what is typed, not for a suggestion picked for something else.
          setHighlighted(-1);
          setIsOpen(true);
        }}
        onFocus={() => setIsOpen(true)}
        onKeyDown={onKeyDown}
        className="w-full pl-10 pr-4 py-2.5 border border-neutral-300 rounded-lg focus:outline-hidden focus:ring-2 focus:ring-primary-500 focus:border-transparent transition-all"
      />
      {listing && (
        <ul
          id={listId}
          role="listbox"
          aria-label="Product suggestions"
          className="absolute left-0 right-0 top-full z-50 mt-1 overflow-hidden rounded-lg border border-neutral-200 bg-white shadow-lg"
        >
          {shown.map((product, index) => (
            <li
              key={product.id}
              id={`${id}-suggestion-${index}`}
              role="option"
              aria-selected={index === highlighted}
              onMouseEnter={() => setHighlighted(index)}
              className={index === highlighted ? 'bg-neutral-100' : undefined}
            >
              <Link to={getProductRoute(product.slug)} onClick={done} className="flex items-center gap-3 px-3 py-2">
                {product.image_url ? (
                  <img src={product.image_url} alt="" loading="lazy" className="h-10 w-10 shrink-0 rounded-md object-cover" />
                ) : (
                  <span className="h-10 w-10 shrink-0 rounded-md bg-neutral-100" />
                )}
                <span className="min-w-0 flex-1">
                  <span className="block truncate text-sm font-medium text-neutral-900">{product.name}</span>
                  {product.category_name && <span className="block truncate text-xs text-neutral-500">{product.category_name}</span>}
                </span>
                <span className="shrink-0 text-sm text-neutral-700">{priceLabel(product)}</span>
              </Link>
            </li>
          ))}
          <li role="presentation" className="border-t border-neutral-100">
            <Link to={searchRoute(term)} onClick={done} className="block px-3 py-2 text-sm text-primary-600 hover:bg-neutral-50">
              See all results for &ldquo;{term}&rdquo;
            </Link>
          </li>
        </ul>
      )}
    </div>
  );
}
