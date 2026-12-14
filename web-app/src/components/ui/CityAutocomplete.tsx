// web-app/src/components/ui/CityAutocomplete.tsx
import React, { useState, useEffect, useRef, useId } from 'react';
import { MapPin, Navigation } from 'lucide-react';
import { keepPreviousData, useQuery } from '@tanstack/react-query';
import { useDebouncedValue } from '../../hooks/useDebouncedValue';
import { addressMetadataService, AutocompleteSuggestion } from '../../services/addressMetadataService';

interface CityAutocompleteProps {
  countryCode: string;
  stateName?: string;
  value: string;
  onChange: (city: string) => void;
  onSelectSuggestion?: (item: { city: string; postalCode?: string; state?: string }) => void;
  error?: string;
  disabled?: boolean;
  placeholder?: string;
  className?: string;
}

export const CityAutocomplete: React.FC<CityAutocompleteProps> = ({
  countryCode,
  stateName,
  value,
  onChange,
  onSelectSuggestion,
  error,
  disabled = false,
  placeholder = 'Enter city or locality',
  className = '',
}) => {
  const [staticSuggestions, setStaticSuggestions] = useState<string[]>([]);
  const [isOpen, setIsOpen] = useState(false);
  const [activeIndex, setActiveIndex] = useState<number>(-1);
  const containerRef = useRef<HTMLDivElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);

  // Load known cities list for quick local filtering
  useEffect(() => {
    let mounted = true;
    addressMetadataService.getCities(countryCode, stateName).then(list => {
      if (mounted) {
        setStaticSuggestions(list);
      }
    });
    return () => {
      mounted = false;
    };
  }, [countryCode, stateName]);

  // Query Address Intelligence autocomplete endpoint when typing (debounced); under two letters, none.
  const typed = value.trim().length >= 2 ? value : '';
  const searched = useDebouncedValue(typed, 250);
  const { data: found = [] } = useQuery({
    queryKey: ['address-autocomplete', countryCode, searched],
    queryFn: () => addressMetadataService.autocompleteAddress(searched, countryCode),
    enabled: searched !== '',
    placeholderData: keepPreviousData,
  });
  const dynamicSuggestions = typed && searched ? found : [];

  // Close suggestions popover when clicking outside
  useEffect(() => {
    const handleClickOutside = (e: MouseEvent) => {
      if (containerRef.current && !containerRef.current.contains(e.target as Node)) {
        setIsOpen(false);
      }
    };
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  // Filter static cities list matching current text
  const filteredStatic = staticSuggestions.filter(city =>
    !value || city.toLowerCase().includes(value.toLowerCase())
  );

  const hasAnySuggestions = dynamicSuggestions.length > 0 || filteredStatic.length > 0;

  const handleInputChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    onChange(e.target.value);
    setIsOpen(true);
    setActiveIndex(-1);
  };

  const handleSelectCity = (city: string, suggestion?: AutocompleteSuggestion) => {
    onChange(city);
    if (onSelectSuggestion && suggestion) {
      onSelectSuggestion({
        city,
        postalCode: suggestion.postal_code,
      });
    }
    setIsOpen(false);
    setActiveIndex(-1);
  };

  const handleKeyDown = (e: React.KeyboardEvent<HTMLInputElement>) => {
    if (!isOpen || !hasAnySuggestions) {
      if (e.key === 'ArrowDown') {
        setIsOpen(true);
      }
      return;
    }

    const totalCount = dynamicSuggestions.length + filteredStatic.length;

    if (e.key === 'ArrowDown') {
      e.preventDefault();
      setActiveIndex(prev => (prev < totalCount - 1 ? prev + 1 : 0));
    } else if (e.key === 'ArrowUp') {
      e.preventDefault();
      setActiveIndex(prev => (prev > 0 ? prev - 1 : totalCount - 1));
    } else if (e.key === 'Enter') {
      if (activeIndex >= 0 && activeIndex < totalCount) {
        e.preventDefault();
        if (activeIndex < dynamicSuggestions.length) {
          const sug = dynamicSuggestions[activeIndex];
          handleSelectCity(sug.main_text, sug);
        } else {
          const staticIdx = activeIndex - dynamicSuggestions.length;
          handleSelectCity(filteredStatic[staticIdx]);
        }
      }
    } else if (e.key === 'Escape') {
      setIsOpen(false);
    }
  };

  const inputId = useId();

  return (
    <div className={`relative ${className}`} ref={containerRef}>
      <label htmlFor={inputId} className="block text-xs font-semibold text-gray-700 uppercase tracking-wider mb-1.5">
        City / Locality <span className="text-red-500">*</span>
      </label>

      <div className="relative">
        <input
          id={inputId}
          ref={inputRef}
          type="text"
          value={value}
          disabled={disabled}
          onChange={handleInputChange}
          onFocus={() => {
            if (hasAnySuggestions) setIsOpen(true);
          }}
          onKeyDown={handleKeyDown}
          placeholder={placeholder}
          autoComplete="address-level2"
          role="combobox"
          aria-expanded={isOpen}
          aria-autocomplete="list"
          className={`w-full px-3.5 py-2.5 bg-white border rounded-xl text-sm transition-all shadow-xs focus:outline-hidden focus:ring-2 ${
            error
              ? 'border-red-300 focus:border-red-500 focus:ring-red-100'
              : 'border-gray-300 hover:border-gray-400 focus:border-indigo-500 focus:ring-indigo-100'
          } ${disabled ? 'bg-gray-50 text-gray-500 cursor-not-allowed' : 'text-gray-900'}`}
        />

        {value && !disabled && (
          <button
            type="button"
            aria-label="Clear city"
            tabIndex={-1}
            onClick={() => {
              onChange('');
              inputRef.current?.focus();
            }}
            className="absolute right-2.5 top-1/2 -translate-y-1/2 text-gray-400 hover:text-gray-600 text-xs px-1"
          >
            ×
          </button>
        )}
      </div>

      {error && <p className="mt-1 text-xs text-red-500">{error}</p>}

      {isOpen && hasAnySuggestions && (
        <div className="absolute z-50 left-0 right-0 mt-1 bg-white border border-gray-200 rounded-xl shadow-lg max-h-60 overflow-y-auto py-1 divide-y divide-gray-100 animate-in fade-in zoom-in-95">
          {/* Dynamic Address Intelligence Autocomplete Suggestions */}
          {dynamicSuggestions.length > 0 && (
            <div>
              <div className="px-3 py-1.5 text-[10px] font-bold uppercase tracking-wider text-indigo-600 bg-indigo-50/50 flex items-center gap-1.5">
                <Navigation className="w-3 h-3 text-indigo-500" />
                <span>Verified Localities</span>
              </div>
              <ul role="listbox">
                {dynamicSuggestions.map((item, index) => {
                  const isFocused = index === activeIndex;
                  return (
                    <li
                      key={item.place_id || item.description}
                      role="option"
                      aria-selected={isFocused}
                      onMouseDown={(e) => {
                        e.preventDefault();
                        handleSelectCity(item.main_text, item);
                      }}
                      className={`px-3 py-2 text-xs flex items-start gap-2.5 cursor-pointer transition-colors ${
                        isFocused ? 'bg-indigo-50 text-indigo-900 font-semibold' : 'hover:bg-gray-50 text-gray-800'
                      }`}
                    >
                      <MapPin className="w-3.5 h-3.5 text-indigo-500 shrink-0 mt-0.5" />
                      <div className="flex-1 min-w-0">
                        <div className="flex items-center justify-between gap-1">
                          <span className="font-medium text-gray-900 truncate">{item.main_text}</span>
                          {item.postal_code && (
                            <span className="text-[10px] text-gray-500 bg-gray-100 px-1.5 py-0.5 rounded font-mono">
                              {item.postal_code}
                            </span>
                          )}
                        </div>
                        {item.secondary_text && (
                          <p className="text-[11px] text-gray-500 truncate mt-0.5">{item.secondary_text}</p>
                        )}
                      </div>
                    </li>
                  );
                })}
              </ul>
            </div>
          )}

          {/* Standard Popular Cities */}
          {filteredStatic.length > 0 && (
            <div>
              <div className="px-3 py-1.5 text-[10px] font-bold uppercase tracking-wider text-gray-400 bg-gray-50">
                Major Cities (or type your own)
              </div>
              <ul role="listbox">
                {filteredStatic.map((city, index) => {
                  const combinedIndex = dynamicSuggestions.length + index;
                  const isSelected = value.toLowerCase() === city.toLowerCase();
                  const isFocused = combinedIndex === activeIndex;
                  return (
                    <li
                      key={city}
                      role="option"
                      aria-selected={isSelected}
                      onMouseDown={(e) => {
                        e.preventDefault();
                        handleSelectCity(city);
                      }}
                      className={`px-3 py-2 text-xs flex items-center gap-2 cursor-pointer transition-colors ${
                        isFocused || isSelected ? 'bg-indigo-50 text-indigo-900 font-semibold' : 'hover:bg-gray-50 text-gray-800'
                      }`}
                    >
                      <MapPin className="w-3.5 h-3.5 text-gray-400 shrink-0" />
                      <span>{city}</span>
                    </li>
                  );
                })}
              </ul>
            </div>
          )}
        </div>
      )}
    </div>
  );
};

export default CityAutocomplete;
