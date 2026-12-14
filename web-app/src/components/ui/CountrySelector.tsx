// web-app/src/components/ui/CountrySelector.tsx
import React, { useState, useEffect, useRef, useId } from 'react';
import { ChevronDown, Search, Check } from 'lucide-react';
import { CountrySummary, addressMetadataService } from '../../services/addressMetadataService';
import { getFlagEmoji } from '../../utils/flags';

interface CountrySelectorProps {
  value: string; // ISO 3166-1 alpha-2 (e.g., 'IN')
  onChange: (countryCode: string) => void;
  disabled?: boolean;
  className?: string;
}

export const CountrySelector: React.FC<CountrySelectorProps> = ({
  value,
  onChange,
  disabled = false,
  className = '',
}) => {
  const [countries, setCountries] = useState<CountrySummary[]>([]);
  const [isOpen, setIsOpen] = useState(false);
  const [search, setSearch] = useState('');
  const [highlighted, setHighlighted] = useState(0);
  const listId = useId();
  const labelId = useId();
  const triggerId = useId();
  const triggerRef = useRef<HTMLButtonElement>(null);
  const dropdownRef = useRef<HTMLDivElement>(null);
  const searchInputRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    let mounted = true;
    addressMetadataService.getCountries().then(list => {
      if (mounted) setCountries(list);
    });
    return () => {
      mounted = false;
    };
  }, []);

  useEffect(() => {
    const handleClickOutside = (event: MouseEvent) => {
      if (dropdownRef.current && !dropdownRef.current.contains(event.target as Node)) {
        setIsOpen(false);
      }
    };
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  useEffect(() => {
    if (isOpen && searchInputRef.current) {
      searchInputRef.current.focus();
    }
  }, [isOpen]);

  const selectedCountry = countries.find(c => c.code.toUpperCase() === (value || 'IN').toUpperCase()) || {
    code: value || 'IN',
    name: value === 'IN' ? 'India' : value,
    phone_code: '+91',
    delivery_supported: true,
  };

  const filteredCountries = countries.filter(c =>
    c.name.toLowerCase().includes(search.toLowerCase()) ||
    c.code.toLowerCase().includes(search.toLowerCase()) ||
    c.phone_code.includes(search)
  );

  const close = () => {
    setIsOpen(false);
    setSearch('');
    setHighlighted(0);
    triggerRef.current?.focus();
  };

  const choose = (code: string) => {
    onChange(code);
    close();
  };

  const moveTo = (index: number) => {
    setHighlighted(index);
    document.getElementById(`${listId}-${index}`)?.scrollIntoView({ block: 'nearest' });
  };

  const onSearchKeyDown = (event: React.KeyboardEvent<HTMLInputElement>) => {
    const count = filteredCountries.length;
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      close();
    } else if (event.key === 'Enter') {
      // Not the form's submit.
      event.preventDefault();
      if (filteredCountries[highlighted]) choose(filteredCountries[highlighted].code);
    } else if ((event.key === 'ArrowDown' || event.key === 'ArrowUp') && count) {
      event.preventDefault();
      moveTo((highlighted + (event.key === 'ArrowDown' ? 1 : -1) + count) % count);
    } else if (event.key === 'Tab') {
      setIsOpen(false);
    }
  };

  return (
    <div className={`relative ${className}`} ref={dropdownRef}>
      <label id={labelId} htmlFor={triggerId} className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
        Country / Region
      </label>
      <button
        id={triggerId}
        // Named by the field and by the country chosen, which is the button's own text.
        aria-labelledby={`${labelId} ${triggerId}`}
        ref={triggerRef}
        type="button"
        disabled={disabled}
        onClick={() => !disabled && setIsOpen(!isOpen)}
        aria-haspopup="listbox"
        aria-expanded={isOpen}
        className={`w-full flex items-center justify-between px-3.5 py-2.5 bg-white border rounded-xl text-left text-sm transition-all shadow-xs ${
          isOpen ? 'border-indigo-500 ring-2 ring-indigo-100' : 'border-gray-300 hover:border-gray-400'
        } ${disabled ? 'opacity-60 cursor-not-allowed bg-gray-50' : 'cursor-pointer'}`}
      >
        <span className="flex items-center gap-2 truncate">
          <span className="text-lg leading-none" role="img" aria-label={selectedCountry.name}>
            {getFlagEmoji(selectedCountry.code)}
          </span>
          <span className="font-medium text-gray-900 truncate">{selectedCountry.name}</span>
          <span className="text-xs text-gray-400 font-mono">({selectedCountry.code})</span>
          {selectedCountry.delivery_supported ? (
            <span className="inline-flex items-center px-1.5 py-0.5 rounded text-[10px] font-medium bg-emerald-50 text-emerald-700 border border-emerald-200">
              Delivery available
            </span>
          ) : (
            <span className="inline-flex items-center px-1.5 py-0.5 rounded text-[10px] font-medium bg-amber-50 text-amber-700 border border-amber-200">
              Shipping unavailable
            </span>
          )}
        </span>
        <ChevronDown className={`w-4 h-4 text-gray-400 transition-transform ${isOpen ? 'rotate-180' : ''}`} />
      </button>

      {isOpen && (
        <div className="absolute z-50 left-0 right-0 mt-1 bg-white border border-gray-200 rounded-xl shadow-xl overflow-hidden animate-in fade-in zoom-in-95">
          <div className="p-2 border-b border-gray-100 bg-gray-50">
            <div className="relative">
              <Search className="w-4 h-4 text-gray-400 absolute left-2.5 top-1/2 -translate-y-1/2" />
              <input
                ref={searchInputRef}
                type="text"
                value={search}
                onChange={(e) => {
                  setSearch(e.target.value);
                  setHighlighted(0);
                }}
                onKeyDown={onSearchKeyDown}
                role="combobox"
                aria-label="Search country or code"
                aria-expanded="true"
                aria-controls={listId}
                aria-autocomplete="list"
                aria-activedescendant={filteredCountries[highlighted] ? `${listId}-${highlighted}` : undefined}
                placeholder="Search country or code..."
                className="w-full pl-8 pr-3 py-1.5 text-xs bg-white border border-gray-200 rounded-lg focus:outline-hidden focus:border-indigo-500 focus:ring-1 focus:ring-indigo-500"
              />
            </div>
          </div>

          <ul className="max-h-60 overflow-y-auto py-1 divide-y divide-gray-50" role="listbox" id={listId}>
            {filteredCountries.length === 0 ? (
              <li className="px-4 py-3 text-xs text-gray-500 text-center">
                No matching countries found
              </li>
            ) : (
              filteredCountries.map((c, index) => {
                const isSelected = c.code.toUpperCase() === (value || 'IN').toUpperCase();
                return (
                  <li
                    key={c.code}
                    id={`${listId}-${index}`}
                    role="option"
                    aria-selected={isSelected}
                    onMouseEnter={() => setHighlighted(index)}
                    onClick={() => choose(c.code)}
                    className={`px-3 py-2 text-xs flex items-center justify-between cursor-pointer transition-colors ${
                      isSelected ? 'bg-indigo-50 text-indigo-900 font-semibold' : index === highlighted ? 'bg-gray-100 text-gray-800' : 'text-gray-800'
                    }`}
                  >
                    <div className="flex items-center gap-2 truncate">
                      <span className="text-base" role="img" aria-label={c.name}>
                        {getFlagEmoji(c.code)}
                      </span>
                      <span className="truncate">{c.name}</span>
                      <span className="text-gray-400 font-mono text-[11px]">{c.phone_code}</span>
                    </div>

                    <div className="flex items-center gap-2 shrink-0">
                      {c.delivery_supported ? (
                        <span className="px-1.5 py-0.5 rounded text-[9px] font-medium bg-emerald-50 text-emerald-700 border border-emerald-200">
                          Delivery
                        </span>
                      ) : (
                        <span className="px-1.5 py-0.5 rounded text-[9px] font-medium bg-gray-100 text-gray-500">
                          Unavailable
                        </span>
                      )}
                      {isSelected && <Check className="w-3.5 h-3.5 text-indigo-600" />}
                    </div>
                  </li>
                );
              })
            )}
          </ul>
        </div>
      )}
    </div>
  );
};

export default CountrySelector;
