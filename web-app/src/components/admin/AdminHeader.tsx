import { useState, useRef, useEffect } from 'react';
import { User, LogOut, ChevronDown, AlertTriangle, Mail } from 'lucide-react';
import { Link, useNavigate } from 'react-router-dom';
import { ROUTES } from '../../config/routes.constants';
import { useAuth } from '../../contexts/AuthContext';
import { useCart } from '../../contexts/CartContext';
import { useStorefront } from '../../contexts/StorefrontContext';
import { authService } from '../../api/authService';
import { toast } from 'react-toastify';

export default function AdminHeader() {
    const navigate = useNavigate();
    const { logout, user } = useAuth();
    const { clearCart } = useCart();
    const { organization } = useStorefront();
    const [isOpen, setIsOpen] = useState(false);
    const [resending, setResending] = useState(false);
    const dropdownRef = useRef<HTMLDivElement>(null);

    useEffect(() => {
        function handleClickOutside(e: MouseEvent) {
            if (dropdownRef.current && !dropdownRef.current.contains(e.target as Node)) {
                setIsOpen(false);
            }
        }
        document.addEventListener('mousedown', handleClickOutside);
        return () => document.removeEventListener('mousedown', handleClickOutside);
    }, []);

    const handleLogout = async () => {
        setIsOpen(false);
        clearCart();
        await logout();
        navigate(ROUTES.HOME, { replace: true });
    };

    const handleResendVerification = async () => {
        if (!user?.email) return;
        setResending(true);
        try {
            const resp = await authService.resendVerificationEmail(user.email);
            if (resp.success) {
                toast.success('Verification email sent! Please check your inbox or server logs.');
            } else {
                toast.error(resp.message || 'Failed to send verification email');
            }
        } catch {
            toast.error('Failed to send verification email');
        } finally {
            setResending(false);
        }
    };

    const getUserInitial = () => user?.name?.charAt(0)?.toUpperCase() || 'A';

    return (
        <header className="bg-white border-b border-neutral-200 sticky top-0 z-30">
            {user?.role === 'admin' && !user?.emailVerified && (
                <div className="bg-amber-500/10 border-b border-amber-500/20 px-4 py-2 flex items-center justify-between text-xs text-amber-800">
                    <div className="flex items-center gap-2">
                        <AlertTriangle className="w-4 h-4 text-amber-600 shrink-0" />
                        <span>Admin email is unverified. For security, verified ownership is required for publishing storefront changes.</span>
                    </div>
                    <button
                        onClick={handleResendVerification}
                        disabled={resending}
                        className="inline-flex items-center gap-1 font-semibold text-amber-900 underline hover:text-amber-700 disabled:opacity-50"
                    >
                        <Mail className="w-3.5 h-3.5" />
                        <span>{resending ? 'Sending...' : 'Resend Verification Email'}</span>
                    </button>
                </div>
            )}
            <div className="flex items-center justify-between px-4 md:px-8 h-16">
                <div className="flex items-center gap-3">
                    <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold bg-neutral-900 text-white tracking-wide">
                        <span className="w-2 h-2 rounded-full bg-emerald-400"></span>
                        Store Admin: {organization?.name || 'Store'}
                    </span>
                </div>
                <div className="flex items-center gap-3">
                    {/* User info — desktop only */}
                    <div className="hidden md:block text-right">
                        <p className="text-sm font-semibold text-neutral-900">
                            {user?.name || 'Admin'}
                        </p>
                        <p className="text-xs text-neutral-500">
                            {user?.email || ''}
                        </p>
                    </div>

                    {/* Avatar + dropdown */}
                    <div className="relative" ref={dropdownRef}>
                        <button
                            onClick={() => setIsOpen(prev => !prev)}
                            className="flex items-center gap-1.5 p-1 rounded-lg hover:bg-neutral-50 border border-transparent hover:border-neutral-200 transition-all"
                            aria-label="Account menu"
                        >
                            <div className="w-9 h-9 bg-gradient-to-br from-primary-600 to-accent-600 rounded-full flex items-center justify-center text-white font-bold text-sm">
                                {getUserInitial()}
                            </div>
                            <ChevronDown
                                className={`hidden md:block w-4 h-4 text-neutral-400 transition-transform duration-200 ${isOpen ? 'rotate-180' : ''}`}
                            />
                        </button>

                        {isOpen && (
                            <div className="absolute right-0 mt-2 w-52 bg-white rounded-xl shadow-lg border border-neutral-100 py-2 z-50 animate-fade-in">
                                {/* User info inside dropdown (mobile) */}
                                <div className="md:hidden px-4 py-2 border-b border-neutral-100 mb-1">
                                    <p className="text-sm font-semibold text-neutral-900 truncate">{user?.name || 'Admin'}</p>
                                    <p className="text-xs text-neutral-500 truncate">{user?.email || ''}</p>
                                </div>

                                <Link
                                    to={ROUTES.HOME}
                                    onClick={() => setIsOpen(false)}
                                    className="flex items-center gap-2.5 px-4 py-2.5 text-sm text-neutral-700 hover:bg-neutral-50 hover:text-primary-600 transition-colors"
                                >
                                    <User className="w-4 h-4" />
                                    View Store
                                </Link>

                                <div className="border-t border-neutral-100 my-1" />

                                <button
                                    onClick={handleLogout}
                                    className="w-full flex items-center gap-2.5 px-4 py-2.5 text-sm text-red-600 hover:bg-red-50 transition-colors"
                                >
                                    <LogOut className="w-4 h-4" />
                                    Logout
                                </button>
                            </div>
                        )}
                    </div>
                </div>
            </div>
        </header>
    );
}