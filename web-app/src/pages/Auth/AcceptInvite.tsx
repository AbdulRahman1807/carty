import { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router';
import { Lock, Package, CheckCircle2, User as UserIcon, AlertTriangle } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import { ROUTES } from '../../config/routes.constants';
import { BRAND } from '../../config/ui.config';
import { useStorefront } from '../../contexts/useStorefront';
import Button from '../../components/ui/Button';
import Input from '../../components/ui/Input';
import PasswordStrengthIndicator from '../../components/auth/PasswordStrengthIndicator';
import ShowPasswordButton from '../../components/auth/ShowPasswordButton';
import { validatePassword } from '../../utils/validators';
import { apiErrorMessage } from '../../utils/apiError';
import { ROLE_LABELS } from '../../utils/roles';
import { teamApi, TeamInvitation } from '../../api/team';

/**
 * The link in a team invitation email: the invited person chooses their password (and can
 * correct their name), then signs in. The link works once and for 7 days.
 */
export default function AcceptInvite() {
    const { config: storefront } = useStorefront();
    const { token = '' } = useParams();
    const [invitation, setInvitation] = useState<TeamInvitation | null>(null);
    const [linkError, setLinkError] = useState<string | null>(null);
    const [name, setName] = useState('');
    const [password, setPassword] = useState('');
    const [confirmPassword, setConfirmPassword] = useState('');
    // One switch for both fields, so the two can be compared.
    const [showPassword, setShowPassword] = useState(false);
    const [isLoading, setIsLoading] = useState(false);
    const [isDone, setIsDone] = useState(false);

    useEffect(() => {
        teamApi
            .getInvitation(token)
            .then((data) => {
                setInvitation(data);
                setName(data.name ?? '');
            })
            .catch((error) => setLinkError(apiErrorMessage(error, 'This invitation link is invalid or has expired.')));
    }, [token]);

    const handleSubmit = async (e: React.FormEvent) => {
        e.preventDefault();
        if (password !== confirmPassword) {
            toast.error('Passwords do not match');
            return;
        }
        if (!validatePassword(password)) {
            toast.error('Password does not meet requirements');
            return;
        }

        setIsLoading(true);
        try {
            await teamApi.acceptInvitation(token, { name: name.trim() || undefined, password, password_confirmation: confirmPassword });
            setIsDone(true);
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't set up your account. Please try again."));
        } finally {
            setIsLoading(false);
        }
    };

    const storeName = invitation?.store_name || storefront?.store_name || BRAND.name;

    const shell = (children: React.ReactNode) => (
        <div className="min-h-screen bg-neutral-50 flex items-center justify-center px-4 py-12">
            <div className="w-full max-w-md">
                <div className="flex justify-center mb-8">
                    <Link to={ROUTES.HOME} className="flex items-center gap-2">
                        <div className="w-10 h-10 bg-gradient-to-br from-primary-600 to-accent-600 rounded-lg flex items-center justify-center">
                            <Package className="w-6 h-6 text-white" />
                        </div>
                        <span className="text-2xl font-bold gradient-text">{storeName}</span>
                    </Link>
                </div>
                <div className="bg-white rounded-2xl shadow-xl p-8">{children}</div>
            </div>
        </div>
    );

    if (isDone) {
        return shell(
            <div className="text-center">
                <div className="w-16 h-16 bg-green-100 rounded-full flex items-center justify-center mx-auto mb-6">
                    <CheckCircle2 className="w-8 h-8 text-green-600" />
                </div>
                <h1 className="text-2xl font-bold text-neutral-900 mb-2">You're all set</h1>
                <p className="text-neutral-600 mb-8">Sign in with {invitation?.email_address} and your new password.</p>
                <Link to={ROUTES.LOGIN}>
                    <Button fullWidth>Go to sign in</Button>
                </Link>
            </div>
        );
    }

    if (linkError) {
        return shell(
            <div className="text-center">
                <div className="w-16 h-16 bg-amber-100 rounded-full flex items-center justify-center mx-auto mb-6">
                    <AlertTriangle className="w-8 h-8 text-amber-600" />
                </div>
                <h1 className="text-2xl font-bold text-neutral-900 mb-2">Link not valid</h1>
                <p className="text-neutral-600 mb-8">{linkError}</p>
                <Link to={ROUTES.LOGIN}>
                    <Button fullWidth variant="outline">Go to sign in</Button>
                </Link>
            </div>
        );
    }

    if (!invitation) {
        return shell(<p className="text-center text-neutral-500">Checking your invitation…</p>);
    }

    return shell(
        <>
            <div className="text-center mb-8">
                <h1 className="text-2xl font-bold text-neutral-900 mb-2">Join the {storeName} team</h1>
                <p className="text-neutral-600">
                    You've been invited as <strong>{ROLE_LABELS[invitation.role].toLowerCase()}</strong>. Choose a password for{' '}
                    <strong>{invitation.email_address}</strong>.
                </p>
            </div>

            <form onSubmit={handleSubmit} className="space-y-6">
                <div className="space-y-4">
                    <Input
                        label="Your name"
                        placeholder="Your name"
                        value={name}
                        onChange={(e) => setName(e.target.value)}
                        leftIcon={<UserIcon className="w-5 h-5" />}
                    />
                    <Input
                        type={showPassword ? 'text' : 'password'}
                        label="Password"
                        placeholder="••••••••"
                        value={password}
                        onChange={(e) => setPassword(e.target.value)}
                        leftIcon={<Lock className="w-5 h-5" />}
                        rightIcon={<ShowPasswordButton shown={showPassword} onToggle={() => setShowPassword((shown) => !shown)} />}
                        autoComplete="new-password"
                        required
                    />
                    <PasswordStrengthIndicator password={password} />
                    <Input
                        type={showPassword ? 'text' : 'password'}
                        label="Confirm password"
                        placeholder="••••••••"
                        value={confirmPassword}
                        onChange={(e) => setConfirmPassword(e.target.value)}
                        leftIcon={<Lock className="w-5 h-5" />}
                        rightIcon={<ShowPasswordButton shown={showPassword} onToggle={() => setShowPassword((shown) => !shown)} />}
                        autoComplete="new-password"
                        required
                    />
                </div>

                <Button type="submit" fullWidth isLoading={isLoading} size="lg">
                    Set up my account
                </Button>
            </form>
        </>
    );
}
