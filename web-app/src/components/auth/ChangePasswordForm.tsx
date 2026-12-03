import { useState } from 'react';
import { Lock } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../ui/Button';
import Input from '../ui/Input';
import PasswordStrengthIndicator from './PasswordStrengthIndicator';
import ShowPasswordButton from './ShowPasswordButton';
import { authService } from '../../api/authService';
import { validatePassword } from '../../utils/validators';
import { apiErrorMessage } from '../../utils/apiError';
import type { User } from '../../types';

/** Changing a signed-in user's password with their current one (Profile). */
export default function ChangePasswordForm({ user }: { user: Pick<User, 'role'> }) {
    const [currentPassword, setCurrentPassword] = useState('');
    const [password, setPassword] = useState('');
    const [confirmPassword, setConfirmPassword] = useState('');
    const [showPassword, setShowPassword] = useState(false);
    const [saving, setSaving] = useState(false);

    const handleSubmit = async (e: React.FormEvent) => {
        e.preventDefault();
        if (!validatePassword(password)) {
            toast.error('Choose a stronger new password.');
            return;
        }
        if (password !== confirmPassword) {
            toast.error("The new passwords don't match.");
            return;
        }
        setSaving(true);
        try {
            await authService.changePassword(user, currentPassword, password, confirmPassword);
            toast.success('Password changed. You were signed out on your other devices.');
            setCurrentPassword('');
            setPassword('');
            setConfirmPassword('');
        } catch (error: unknown) {
            toast.error(apiErrorMessage(error, "Couldn't change the password"));
        } finally {
            setSaving(false);
        }
    };

    const eye = <ShowPasswordButton shown={showPassword} onToggle={() => setShowPassword((shown) => !shown)} />;
    const type = showPassword ? 'text' : 'password';

    return (
        <form onSubmit={handleSubmit} className="space-y-4 max-w-md">
            <Input
                type={type}
                label="Current password"
                value={currentPassword}
                onChange={(e) => setCurrentPassword(e.target.value)}
                leftIcon={<Lock className="w-5 h-5" />}
                rightIcon={eye}
                autoComplete="current-password"
                required
            />
            <Input
                type={type}
                label="New password"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                leftIcon={<Lock className="w-5 h-5" />}
                rightIcon={eye}
                autoComplete="new-password"
                required
            />
            <PasswordStrengthIndicator password={password} />
            <Input
                type={type}
                label="Confirm new password"
                value={confirmPassword}
                onChange={(e) => setConfirmPassword(e.target.value)}
                leftIcon={<Lock className="w-5 h-5" />}
                rightIcon={eye}
                autoComplete="new-password"
                required
            />
            <Button type="submit" isLoading={saving}>
                Change password
            </Button>
        </form>
    );
}
