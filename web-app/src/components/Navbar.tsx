
import { ShoppingCart, Search, Menu, X, User as UserIcon, Heart, Package, LogOut, Settings, ChevronDown } from 'lucide-react';
import { Link, useNavigate } from 'react-router-dom';
import { useState, useRef, useEffect } from 'react';
import { ROUTES } from '../config/routes.constants';
import { useAuth } from '../contexts/AuthContext';
import { useCart } from '../contexts/CartContext';
import { NAVBAR, BRAND } from '../config/ui.config';
import { addWishlistListener, getWishlistCount } from '../utils/wishlist';
import { useStorefront } from '../contexts/StorefrontContext';
import { isStoreTeam } from '../utils/roles';
import ResponsiveImage from './ui/ResponsiveImage';

export default function Navbar() {
  const { config: storefront } = useStorefront();
  const [isMobileMenuOpen, setIsMobileMenuOpen] = useState(false);
  const [isUserMenuOpen, setIsUserMenuOpen] = useState(false);
  const { itemCount: cartCount } = useCart();
  const { user, logout, isAuthenticated } = useAuth();
  const navigate = useNavigate();
  const dropdownRef = useRef<HTMLDivElement>(null);
  const [searchQuery, setSearchQuery] = useState("");
  const [wishlistCount, setWishlistCount] = useState(0);

  const navLinks = storefront?.navigation && storefront.navigation.length > 0
    ? storefront.navigation
    : [
        { label: NAVBAR.nav.home, path: ROUTES.HOME },
        { label: NAVBAR.nav.products, path: ROUTES.PRODUCTS },
      ];

  useEffect(() => {
    function handleClickOutside(event: MouseEvent) {
      if (dropdownRef.current && !dropdownRef.current.contains(event.target as Node)) {
        setIsUserMenuOpen(false);
      }
    }
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  useEffect(() => {
    if (!isAuthenticated) {
      setWishlistCount(0);
      return;
    }

    const syncWishlist = () => setWishlistCount(getWishlistCount());
    syncWishlist();
    return addWishlistListener(syncWishlist);
  }, [isAuthenticated]);

  const handleLogout = () => {
    setIsUserMenuOpen(false);
    setIsMobileMenuOpen(false);
    navigate(ROUTES.HOME);
    logout();
  };

  const getUserInitial = () => {
    return user?.name?.charAt(0)?.toUpperCase() || 'U';
  };

  const getUserFirstName = () => {
    return user?.name?.split(' ')[0] || 'User';
  };

  return (
    <nav className="bg-white shadow-md sticky top-0 z-50 border-b border-neutral-100">
      <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8">
        <div className="flex justify-between items-center h-16">
          {/* Logo */}
          <div className="flex items-center gap-8">
            <Link to={ROUTES.HOME} className="flex items-center gap-2">
              {storefront?.logo ? (
                <ResponsiveImage
                  image={storefront.logo}
                  alt={storefront.store_name || BRAND.name}
                  sizes="160px"
                  priority
                  className="h-10 w-auto max-w-[10rem] object-contain"
                />
              ) : (
                <>
                  <div className="w-10 h-10 bg-gradient-to-br from-primary-600 to-accent-600 rounded-lg flex items-center justify-center">
                    <Package className="w-6 h-6 text-white" />
                  </div>
                  <span className="text-2xl font-bold gradient-text hidden sm:block">{storefront?.store_name || BRAND.name}</span>
                </>
              )}
            </Link>

            {/* Desktop Navigation */}
            <div className="hidden md:flex gap-6">
              {navLinks.map((link) => (
                <Link
                  key={link.path}
                  to={link.path}
                  className="text-neutral-700 hover:text-primary-600 font-medium transition-colors relative group"
                >
                  {link.label}
                  <span className="absolute bottom-0 left-0 w-0 h-0.5 bg-gradient-to-r from-primary-600 to-accent-600 group-hover:w-full transition-all duration-300" />
                </Link>
              ))}
            </div>
          </div>

          {/* Search Bar - Desktop */}
          <div className="hidden md:flex items-center gap-4 flex-1 max-w-md mx-8">
            <div className="relative w-full">
              <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-5 h-5 text-neutral-400" />
              <input
                type="text"
                placeholder={NAVBAR.searchPlaceholder}
                value={searchQuery}
                onChange={(e) => setSearchQuery(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter" && searchQuery.trim()) {
                    navigate(`${ROUTES.PRODUCTS}?search=${encodeURIComponent(searchQuery)}`);
                    setSearchQuery("");
                  }
                }}
                className="w-full pl-10 pr-4 py-2.5 border border-neutral-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-primary-500 focus:border-transparent transition-all"
              />
            </div>
          </div>

          {/* Right Actions */}
          <div className="flex items-center gap-3">
            {/* Wishlist */}
            <Link
              to={isAuthenticated ? `${ROUTES.PROFILE}?tab=wishlist` : ROUTES.LOGIN}
              className="hidden sm:flex p-2.5 hover:bg-neutral-100 rounded-lg transition-colors relative"
            >
              <Heart className="w-5 h-5 text-neutral-700" />
              {isAuthenticated && wishlistCount > 0 && (
                <span className="absolute -top-1 -right-1 bg-gradient-to-r from-primary-600 to-accent-600 text-white text-xs rounded-full w-5 h-5 flex items-center justify-center font-semibold">
                  {wishlistCount}
                </span>
              )}
            </Link>

            {/* Cart */}
            <Link
              to={ROUTES.CART}
              className="relative p-2.5 hover:bg-neutral-100 rounded-lg transition-colors"
            >
              <ShoppingCart className="w-5 h-5 text-neutral-700" />
              {cartCount > 0 && (
                <span className="absolute -top-1 -right-1 bg-gradient-to-r from-primary-600 to-accent-600 text-white text-xs rounded-full w-5 h-5 flex items-center justify-center font-semibold">
                  {cartCount}
                </span>
              )}
            </Link>

            {/* User Menu */}
            {isAuthenticated && user ? (
              <div className="relative" ref={dropdownRef}>
                <button
                  onClick={() => setIsUserMenuOpen(!isUserMenuOpen)}
                  className="hidden sm:flex items-center gap-2 p-1.5 pr-3 rounded-lg hover:bg-neutral-50 border border-transparent hover:border-neutral-200 transition-all"
                >
                  <div className="w-8 h-8 bg-gradient-to-br from-primary-600 to-accent-600 rounded-full flex items-center justify-center text-white font-bold text-sm">
                    {getUserInitial()}
                  </div>
                  <span className="font-medium text-sm text-neutral-700 max-w-[100px] truncate">
                    {getUserFirstName()}
                  </span>
                  <ChevronDown className={`w-4 h-4 text-neutral-400 transition-transform ${isUserMenuOpen ? 'rotate-180' : ''}`} />
                </button>

                {/* Dropdown */}
                {isUserMenuOpen && (
                  <div className="absolute right-0 mt-2 w-56 bg-white rounded-xl shadow-lg border border-neutral-100 py-2 animate-fade-in z-50">
                    <div className="px-4 py-3 border-b border-neutral-100">
                      <p className="text-sm font-semibold text-neutral-900 truncate">{user.name || 'User'}</p>
                      <p className="text-xs text-neutral-500 truncate">{user.email || ''}</p>
                    </div>

                    <div className="py-1">
                      <Link
                        to={ROUTES.PROFILE}
                        className="flex items-center gap-2 px-4 py-2 text-sm text-neutral-700 hover:bg-neutral-50 hover:text-primary-600" onClick={() => setIsUserMenuOpen(false)}
                      >
                        <UserIcon className="w-4 h-4" />
                        {NAVBAR.menu.myProfile}
                      </Link>
                      <Link
                        to={`${ROUTES.PROFILE}?tab=wishlist`}
                        className="flex items-center gap-2 px-4 py-2 text-sm text-neutral-700 hover:bg-neutral-50 hover:text-primary-600"
                        onClick={() => setIsUserMenuOpen(false)}
                      >
                        <Heart className="w-4 h-4" />
                        {NAVBAR.menu.myWishlist}
                      </Link>

                      <Link
                        to="/profile?tab=orders"
                        className="flex items-center gap-2 px-4 py-2 text-sm text-neutral-700 hover:bg-neutral-50 hover:text-primary-600"
                        onClick={() => setIsUserMenuOpen(false)}
                      >
                        <Package className="w-4 h-4" />
                        {NAVBAR.menu.myOrders}
                      </Link>
                      {isStoreTeam(user) && (
                        <Link
                          to={ROUTES.ADMIN_DASHBOARD}
                          className="flex items-center gap-2 px-4 py-2 text-sm text-neutral-700 hover:bg-neutral-50 hover:text-primary-600"
                          onClick={() => setIsUserMenuOpen(false)}
                        >
                          <Settings className="w-4 h-4" />
                          {NAVBAR.menu.adminDashboard}
                        </Link>
                      )}
                    </div>

                    <div className="border-t border-neutral-100 mt-1 pt-1">
                      <button
                        onClick={handleLogout}
                        className="w-full flex items-center gap-2 px-4 py-2 text-sm text-red-600 hover:bg-red-50"
                      >
                        <LogOut className="w-4 h-4" />
                        {NAVBAR.menu.signOut}
                      </button>
                    </div>
                  </div>
                )}
              </div>
            ) : (
              <Link
                to={ROUTES.LOGIN}
                className="hidden sm:flex items-center gap-2 px-4 py-2 bg-gradient-to-r from-primary-600 to-primary-500 text-white rounded-lg hover:from-primary-700 hover:to-primary-600 transition-all shadow-md hover:shadow-lg"
              >
                <UserIcon className="w-4 h-4" />
                <span className="font-semibold">{NAVBAR.login}</span>
              </Link>
            )}

            {/* Mobile Menu Button */}
            <button
              onClick={() => setIsMobileMenuOpen(!isMobileMenuOpen)}
              className="md:hidden p-2 hover:bg-neutral-100 rounded-lg transition-colors"
            >
              {isMobileMenuOpen ? (
                <X className="w-6 h-6 text-neutral-700" />
              ) : (
                <Menu className="w-6 h-6 text-neutral-700" />
              )}
            </button>
          </div>
        </div>

        {/* Mobile Search */}
        <div className="md:hidden pb-3">
          <div className="relative">
            <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-5 h-5 text-neutral-400" />
            <input
              type="text"
              placeholder={NAVBAR.searchPlaceholder}
              className="w-full pl-10 pr-4 py-2.5 border border-neutral-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-primary-500 focus:border-transparent"
            />
          </div>
        </div>
      </div>

      {/* Mobile Menu */}
      {isMobileMenuOpen && (
        <div className="md:hidden border-t border-neutral-200 bg-white animate-fade-in">
          <div className="px-4 py-4 space-y-3">
            {navLinks.map((link) => (
              <Link
                key={link.path}
                to={link.path}
                className="block px-4 py-3 text-neutral-700 hover:bg-neutral-100 rounded-lg font-medium transition-colors"
                onClick={() => setIsMobileMenuOpen(false)}
              >
                {link.label}
              </Link>
            ))}

            {isAuthenticated && user ? (
              <>
                <div className="border-t border-neutral-100 my-2 pt-2">
                  <div className="px-4 py-2 flex items-center gap-3">
                    <div className="w-8 h-8 bg-primary-100 rounded-full flex items-center justify-center text-primary-600 font-bold">
                      {getUserInitial()}
                    </div>
                    <div>
                      <p className="text-sm font-semibold text-neutral-900">{user.name || 'User'}</p>
                      <p className="text-xs text-neutral-500">{user.email || ''}</p>
                    </div>
                  </div>
                  <Link
                    to={ROUTES.PROFILE}
                    className="block px-4 py-3 text-neutral-700 hover:bg-neutral-100 rounded-lg font-medium transition-colors"
                    onClick={() => setIsMobileMenuOpen(false)}
                  >
                    {NAVBAR.menu.myProfile}
                  </Link>
                  <Link
                    to={`${ROUTES.PROFILE}?tab=wishlist`}
                    className="block px-4 py-3 text-neutral-700 hover:bg-neutral-100 rounded-lg font-medium transition-colors"
                    onClick={() => setIsMobileMenuOpen(false)}
                  >
                    {NAVBAR.menu.myWishlist}
                  </Link>
                  <Link
                    to="/profile?tab=orders"
                    className="block px-4 py-3 text-neutral-700 hover:bg-neutral-100 rounded-lg font-medium transition-colors"
                    onClick={() => setIsMobileMenuOpen(false)}
                  >
                    {NAVBAR.menu.myOrders}
                  </Link>
                  {isStoreTeam(user) && (
                    <Link
                      to={ROUTES.ADMIN_DASHBOARD}
                      className="block px-4 py-3 text-neutral-700 hover:bg-neutral-100 rounded-lg font-medium transition-colors"
                      onClick={() => setIsMobileMenuOpen(false)}
                    >
                      {NAVBAR.menu.adminDashboard}
                    </Link>
                  )}
                  <button
                    onClick={handleLogout}
                    className="w-full text-left px-4 py-3 text-red-600 hover:bg-red-50 rounded-lg font-medium transition-colors"
                  >
                    {NAVBAR.menu.signOut}
                  </button>
                </div>
              </>
            ) : (
              <Link
                to={ROUTES.LOGIN}
                className="block px-4 py-3 bg-gradient-to-r from-primary-600 to-primary-500 text-white rounded-lg font-semibold text-center"
                onClick={() => setIsMobileMenuOpen(false)}
              >
                {NAVBAR.login}
              </Link>
            )}
          </div>
        </div>
      )}
    </nav>
  );
}