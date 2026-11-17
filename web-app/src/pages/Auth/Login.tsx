import { Link, useNavigate, useLocation } from 'react-router';
import { Mail, Lock, ArrowRight, Eye, EyeOff, Phone } from 'lucide-react';
import { ROUTES } from '../../config/routes.constants';
import { UI_CONFIG } from '../../config/ui.config';
import Input from '../../components/ui/Input';
import AuthSidePanel from '../../components/auth/AuthSidePanel';
import { useState } from 'react';
import { useAuth } from '../../contexts/AuthContext';
import { toast } from 'react-toastify/unstyled';
import { isStoreTeam } from '../../utils/roles';

const { auth, messages } = UI_CONFIG;

export default function Login() {
  const location = useLocation();
  const searchParams = new URLSearchParams(location.search);
  const initialEmail = searchParams.get('email') || '';
  const [identifier, setIdentifier] = useState(initialEmail);
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const { login, isLoading } = useAuth();
  const navigate = useNavigate();

  const from = location.state?.from?.pathname || ROUTES.HOME;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    try {
      const response = await login(identifier, password);
      if (response.success) {
        toast.success(messages.success.loginSuccess);
        const user = (response as any).user;
        if (isStoreTeam(user)) {
          navigate(ROUTES.ADMIN_DASHBOARD, { replace: true });
        } else {
          navigate(from === ROUTES.LOGIN ? ROUTES.HOME : from, { replace: true });
        }
      } else {
        toast.error(response.message);
      }
    } catch {
      toast.error(messages.error.genericError);
    }
  };

  return (
    <div className="h-screen bg-gray-50 flex">

      {/* ── LEFT: Form ── */}
      <div className="flex-1 flex items-center justify-center px-6 py-14">
        <div className="w-full max-w-md">

          {/* Logo 
          <Link to={ROUTES.HOME} className="inline-flex items-center gap-2.5 mb-10">
            <div className="w-10 h-10 bg-indigo-600 rounded-xl flex items-center justify-center shadow-sm shadow-indigo-200">
              <Package className="w-5 h-5 text-white" />
            </div>
            <span className="text-xl font-bold text-gray-900">{brand.name}</span>
          </Link>*/}

          {/* Heading */}
          <div className="mb-8">
            <h1 className="text-4xl font-bold text-gray-900 tracking-tight mb-1.5">
              {auth.login.title}
            </h1>
            <p className="text-gray-400 text-sm">{auth.login.subtitle}</p>
          </div>

          {/* Form */}
          <form onSubmit={handleSubmit} className="space-y-4">
            <Input
              type="text"
              label={auth.login.identifierLabel}
              placeholder={auth.login.identifierPlaceholder}
              value={identifier}
              onChange={(e) => setIdentifier(e.target.value)}
              leftIcon={
                identifier.replace(/\D/g, '').length >= 6
                  ? <Phone className="w-4 h-4" />
                  : <Mail className="w-4 h-4" />
              }
              required
            />

            <div>
              <Input
                type={showPassword ? 'text' : 'password'}
                label={auth.register.fields.password.label}
                placeholder={auth.register.fields.password.placeholder}
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                leftIcon={<Lock className="w-4 h-4" />}
                rightIcon={
                  <button
                    type="button"
                    onClick={() => setShowPassword(prev => !prev)}
                    className="focus:outline-none"
                    aria-label={showPassword ? 'Hide password' : 'Show password'}
                  >
                    {showPassword ? (
                      <EyeOff className="w-4 h-4 text-gray-400 hover:text-gray-600" />
                    ) : (
                      <Eye className="w-4 h-4 text-gray-400 hover:text-gray-600" />
                    )}
                  </button>
                }
                required
              />
            </div>

            <div className="flex items-center justify-between">
              <label className="flex items-center gap-2 cursor-pointer">
                <input
                  type="checkbox"
                  className="w-4 h-4 rounded border-gray-300 text-indigo-600 focus:ring-indigo-500"
                />
                <span className="text-sm text-gray-500">{auth.login.rememberMe}</span>
              </label>
              <Link
                to={ROUTES.FORGOT_PASSWORD}
                className="text-sm text-indigo-600 hover:text-indigo-700 font-medium"
              >
                Forgot password?
              </Link>
            </div>

            <button
              type="submit"
              disabled={isLoading}
              className="w-full h-11 flex items-center justify-center gap-2
                         bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold
                         rounded-xl transition-all shadow-sm shadow-indigo-200
                         disabled:opacity-70 disabled:cursor-not-allowed"
            >
              {isLoading ? (
                <span className="flex items-center gap-2">
                  <svg className="animate-spin w-4 h-4" fill="none" viewBox="0 0 24 24">
                    <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                    <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8v8z" />
                  </svg>
                  Signing in…
                </span>
              ) : (
                <>
                  {auth.login.submitButton}
                  <ArrowRight className="w-4 h-4" />
                </>
              )}
            </button>
          </form>

          {/* Footer */}
          <div className="mt-8 text-center text-sm space-y-2">
            <p className="text-gray-500">
              {auth.login.noAccount}{' '}
              <Link to={ROUTES.REGISTER} className="font-bold text-indigo-600 hover:text-indigo-700">
                {auth.login.createAccount}
              </Link>
            </p>
          </div>
        </div>
      </div>

      <AuthSidePanel intro="Sign in to see your orders and check out faster." />

    </div>
  );
}
