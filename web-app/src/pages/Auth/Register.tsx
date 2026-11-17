import { Link, useNavigate } from 'react-router';
import { Mail, Lock, User, ArrowRight, Package, Shield, Sparkles, Phone, Eye, EyeOff } from 'lucide-react';
import { ROUTES } from '../../config/routes.constants';
import { UI_CONFIG } from '../../config/ui.config';
import Input from '../../components/ui/Input';
import { useState } from 'react';
import { useAuth } from '../../contexts/AuthContext';
import { toast } from 'react-toastify/unstyled';
import PasswordStrengthIndicator from '../../components/auth/PasswordStrengthIndicator';
import { validateEmail, validatePhone, validatePassword } from '../../utils/validators';

const { auth, messages } = UI_CONFIG;

export default function Register() {
  const [formData, setFormData] = useState({
    name: '',
    email: '',
    phone: '',
    password: '',
    confirmPassword: '',
  });
  const [showPassword, setShowPassword] = useState(false);
  const [showConfirmPassword, setShowConfirmPassword] = useState(false);
  const [duplicateEmailError, setDuplicateEmailError] = useState<string | null>(null);
  const { register, isLoading } = useAuth();
  const navigate = useNavigate();

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    if (!validateEmail(formData.email)) {
      toast.error(messages.validation.invalidEmail);
      return;
    }
    if (formData.phone && !validatePhone(formData.phone)) {
      toast.error(messages.validation.invalidPhone);
      return;
    }
    if (formData.password.length < 8) {
      toast.error('Password must be at least 8 characters long.');
      return;
    }
    if (!validatePassword(formData.password)) {
      toast.error('Password is too weak. Please include a mix of uppercase, lowercase, numbers, or symbols.');
      return;
    }
    if (formData.password !== formData.confirmPassword) {
      toast.error(messages.validation.passwordsDoNotMatch);
      return;
    }

    setDuplicateEmailError(null);
    try {
      const response = await register({
        name: formData.name,
        email: formData.email,
        password: formData.password,
        phone: formData.phone,
      });

      if (response.success) {
        toast.success(messages.success.registerSuccess);
        navigate(ROUTES.HOME, { replace: true });
      } else {
        const errorMsg = response.message || '';
        if (/already (been taken|exists|registered)/i.test(errorMsg) || /email.*taken/i.test(errorMsg)) {
          setDuplicateEmailError(formData.email);
        }
        toast.error(errorMsg);
      }
    } catch (err: any) {
      const errorMsg = err?.message || err?.error || '';
      if (/already (been taken|exists|registered)/i.test(errorMsg) || /email.*taken/i.test(errorMsg)) {
        setDuplicateEmailError(formData.email);
      }
      toast.error(errorMsg || messages.error.genericError);
    }
  };

  return (
    <div className="min-h-screen bg-gray-50 flex">

      {/* ── LEFT: Form ── */}
      <div className="flex-1 flex items-center justify-center px-6 py-14">
        <div className="w-full max-w-md">

          {/* Logo 
          <Link to={ROUTES.HOME} className="inline-flex items-center gap-2.5 mb-10">
            <div className="w-10 h-10 bg-indigo-600 rounded-xl flex items-center justify-center shadow-sm shadow-indigo-200">
              <Package className="w-5 h-5 text-white" />
            </div>
            <span className="text-xl font-bold text-gray-900">{brand.name}</span>
          </Link> */}

          {/* Heading */}
          <div className="mb-8">
            <h1 className="text-4xl font-bold text-gray-900 tracking-tight mb-1.5">
              {auth.register.title}
            </h1>
            <p className="text-gray-400 text-sm">{auth.register.subtitle}</p>
          </div>

          {/* Duplicate email alert banner */}
          {duplicateEmailError && (
            <div className="mb-6 p-4 bg-amber-50 border border-amber-200 rounded-2xl text-amber-900 text-sm flex flex-col sm:flex-row items-start sm:items-center justify-between gap-3 shadow-sm">
              <div>
                <p className="font-bold text-amber-950">Account already exists</p>
                <p className="text-xs text-amber-800 mt-0.5">An account with <strong>{duplicateEmailError}</strong> is already registered.</p>
              </div>
              <Link
                to={`${ROUTES.LOGIN}?email=${encodeURIComponent(duplicateEmailError)}`}
                className="inline-flex items-center gap-1.5 px-3.5 py-2 bg-indigo-600 hover:bg-indigo-700 text-white font-bold text-xs rounded-xl transition-colors whitespace-nowrap shadow-sm"
              >
                Sign In Instead <ArrowRight className="w-3.5 h-3.5" />
              </Link>
            </div>
          )}

          {/* Form */}
          <form onSubmit={handleSubmit} className="space-y-4">
            <Input
              label={auth.register.fields.fullName.label}
              placeholder={auth.register.fields.fullName.placeholder}
              value={formData.name}
              onChange={(e) => setFormData({ ...formData, name: e.target.value })}
              leftIcon={<User className="w-4 h-4" />}
              required
            />
            <Input
              type="email"
              label={auth.register.fields.email.label}
              placeholder={auth.register.fields.email.placeholder}
              value={formData.email}
              onChange={(e) => {
                setFormData({ ...formData, email: e.target.value });
                if (duplicateEmailError) setDuplicateEmailError(null);
              }}
              leftIcon={<Mail className="w-4 h-4" />}
              required
            />
            <Input
              type="tel"
              label={auth.register.fields.phone.label}
              placeholder="+91 XXXXX XXXXX"
              value={formData.phone}
              onChange={(e) => setFormData({ ...formData, phone: e.target.value })}
              leftIcon={<Phone className="w-4 h-4" />}
            />
            <div className="space-y-3">
              <Input
                type={showPassword ? 'text' : 'password'}
                label={auth.register.fields.password.label}
                placeholder={auth.register.fields.password.placeholder}
                value={formData.password}
                onChange={(e) => setFormData({ ...formData, password: e.target.value })}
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
              <PasswordStrengthIndicator password={formData.password} showRequirements={true} />
            </div>
            <Input
              type={showConfirmPassword ? 'text' : 'password'}
              label={auth.register.fields.confirmPassword.label}
              placeholder={auth.register.fields.confirmPassword.placeholder}
              value={formData.confirmPassword}
              onChange={(e) => setFormData({ ...formData, confirmPassword: e.target.value })}
              leftIcon={<Lock className="w-4 h-4" />}
              rightIcon={
                <button
                  type="button"
                  onClick={() => setShowConfirmPassword(prev => !prev)}
                  className="focus:outline-none"
                  aria-label={showConfirmPassword ? 'Hide password' : 'Show password'}
                >
                  {showConfirmPassword ? (
                    <EyeOff className="w-4 h-4 text-gray-400 hover:text-gray-600" />
                  ) : (
                    <Eye className="w-4 h-4 text-gray-400 hover:text-gray-600" />
                  )}
                </button>
              }
              required
            />

            <div className="flex items-start gap-2">
              <input
                type="checkbox"
                className="w-4 h-4 mt-0.5 rounded border-gray-300 text-indigo-600 focus:ring-indigo-500"
                required
              />
              <span className="text-sm text-gray-500">
                I agree to the{' '}
                <Link to={ROUTES.TERMS} className="text-indigo-600 hover:text-indigo-700 font-medium">Terms of Service</Link>
                {' '}and{' '}
                <Link to={ROUTES.PRIVACY} className="text-indigo-600 hover:text-indigo-700 font-medium">Privacy Policy</Link>
              </span>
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
                  Creating account…
                </span>
              ) : (
                <>
                  {auth.register.submitButton}
                  <ArrowRight className="w-4 h-4" />
                </>
              )}
            </button>
          </form>

          {/* Footer */}
          <div className="mt-8 text-center text-sm">
            <p className="text-gray-500">
              {auth.register.haveAccount}{' '}
              <Link to={ROUTES.LOGIN} className="font-bold text-indigo-600 hover:text-indigo-700">
                {auth.register.signIn}
              </Link>
            </p>
          </div>
        </div>
      </div>

      {/* ── RIGHT: Branding panel ── */}
      <div className="hidden lg:flex flex-1 relative overflow-hidden bg-gradient-to-br from-slate-900 via-indigo-950 to-slate-900">
        <div className="absolute -top-32 -right-32 w-[500px] h-[500px] bg-indigo-600/20 rounded-full blur-3xl pointer-events-none" />
        <div className="absolute bottom-0 left-0 w-80 h-80 bg-violet-500/15 rounded-full blur-2xl pointer-events-none" />
        <div
          className="absolute inset-0 opacity-[0.04] pointer-events-none"
          style={{
            backgroundImage:
              'linear-gradient(rgba(255,255,255,0.5) 1px, transparent 1px), linear-gradient(90deg, rgba(255,255,255,0.5) 1px, transparent 1px)',
            backgroundSize: '48px 48px',
          }}
        />

        <div className="relative z-10 flex flex-col justify-center px-14 text-white">
          <div className="w-14 h-14 bg-white/10 backdrop-blur-md rounded-2xl flex items-center justify-center mb-8">
            <Sparkles className="w-7 h-7 text-indigo-300" />
          </div>

          <h2 className="text-5xl font-bold leading-tight mb-5">
            Join the Community
          </h2>
          <p className="text-slate-400 text-lg leading-relaxed mb-10 max-w-sm">
            Create an account to unlock exclusive deals, track orders, and get personalised recommendations.
          </p>

          <div className="space-y-5">
            {[
              { icon: <Shield className="w-5 h-5 text-indigo-300" />, title: 'Member Benefits', desc: 'Early access to sales and exclusive member-only discounts' },
              { icon: <Package className="w-5 h-5 text-indigo-300" />, title: 'Order Tracking', desc: 'Real-time updates on your delivery status' },
              { icon: <Sparkles className="w-5 h-5 text-indigo-300" />, title: 'Wishlist', desc: 'Save favourites and get notified when prices drop' },
            ].map((f, i) => (
              <div key={i} className="flex items-start gap-4">
                <div className="w-10 h-10 bg-indigo-500/20 border border-indigo-500/30 rounded-xl flex items-center justify-center flex-shrink-0">
                  {f.icon}
                </div>
                <div>
                  <h3 className="font-bold text-sm mb-0.5">{f.title}</h3>
                  <p className="text-slate-400 text-sm">{f.desc}</p>
                </div>
              </div>
            ))}
          </div>
        </div>
      </div>

    </div>
  );
}
