import { Link, useNavigate } from 'react-router';
import { Mail, Lock, User, ArrowRight, Phone, Eye, EyeOff } from 'lucide-react';
import { ROUTES } from '../../config/routes.constants';
import { UI_CONFIG } from '../../config/ui.config';
import Input from '../../components/ui/Input';
import AuthSidePanel from '../../components/auth/AuthSidePanel';
import { useId, useState } from 'react';
import { useAuth } from '../../contexts/useAuth';
import { toast } from 'react-toastify/unstyled';
import PasswordStrengthIndicator from '../../components/auth/PasswordStrengthIndicator';
import { validateEmail, validatePhone, validatePassword } from '../../utils/validators';
import { apiErrorMessage } from '../../utils/apiError';

const { auth, messages } = UI_CONFIG;

// The server's answer when the email has an account here ("Email address is already in use").
// About the email only: a phone number in use says so in the message instead.
const isDuplicateEmail = (message: string) => /email[^.]*already (in use|been taken|exists|registered)/i.test(message);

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
  const termsId = useId();
  const { register } = useAuth();
  const [isLoading, setIsLoading] = useState(false);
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
    setIsLoading(true);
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
        if (isDuplicateEmail(errorMsg)) {
          setDuplicateEmailError(formData.email);
        }
        toast.error(errorMsg);
      }
    } catch (err: unknown) {
      const errorMsg = apiErrorMessage(err, '');
      if (isDuplicateEmail(errorMsg)) {
        setDuplicateEmailError(formData.email);
      }
      toast.error(errorMsg || messages.error.genericError);
    } finally {
      setIsLoading(false);
    }
  };

  return (
    <div className="min-h-screen bg-gray-50 flex">

      {/* ── LEFT: Form ── */}
      <div className="flex-1 flex items-center justify-center px-6 py-14">
        <div className="w-full max-w-md">

          {/* Logo 
          <Link to={ROUTES.HOME} className="inline-flex items-center gap-2.5 mb-10">
            <div className="w-10 h-10 bg-indigo-600 rounded-xl flex items-center justify-center shadow-xs shadow-indigo-200">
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
            <div className="mb-6 p-4 bg-amber-50 border border-amber-200 rounded-2xl text-amber-900 text-sm flex flex-col sm:flex-row items-start sm:items-center justify-between gap-3 shadow-xs">
              <div>
                <p className="font-bold text-amber-950">Account already exists</p>
                <p className="text-xs text-amber-800 mt-0.5">An account with <strong>{duplicateEmailError}</strong> is already registered.</p>
              </div>
              <Link
                to={`${ROUTES.LOGIN}?email=${encodeURIComponent(duplicateEmailError)}`}
                className="inline-flex items-center gap-1.5 px-3.5 py-2 bg-indigo-600 hover:bg-indigo-700 text-white font-bold text-xs rounded-xl transition-colors whitespace-nowrap shadow-xs"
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
                    className="focus:outline-hidden"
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
                  className="focus:outline-hidden"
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
                id={termsId}
                type="checkbox"
                className="w-4 h-4 mt-0.5 rounded border-gray-300 text-indigo-600 focus:ring-indigo-500"
                required
              />
              <label htmlFor={termsId} className="text-sm text-gray-500">
                I agree to the{' '}
                <Link to={ROUTES.TERMS} target="_blank" rel="noopener noreferrer" className="text-indigo-600 hover:text-indigo-700 font-medium">Terms of Service</Link>
                {' '}and{' '}
                <Link to={ROUTES.PRIVACY} target="_blank" rel="noopener noreferrer" className="text-indigo-600 hover:text-indigo-700 font-medium">Privacy Policy</Link>
              </label>
            </div>

            <button
              type="submit"
              disabled={isLoading}
              className="w-full h-11 flex items-center justify-center gap-2
                         bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold
                         rounded-xl transition-all shadow-xs shadow-indigo-200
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

      <AuthSidePanel intro="An account keeps your orders, addresses and wishlist together." />

    </div>
  );
}
