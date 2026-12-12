import { Eye, EyeOff } from 'lucide-react';

interface ShowPasswordButtonProps {
    shown: boolean;
    onToggle: () => void;
}

/** The eye button inside a password field (Input's rightIcon) that shows or hides what was typed. */
export default function ShowPasswordButton({ shown, onToggle }: ShowPasswordButtonProps) {
    return (
        <button
            type="button"
            onClick={onToggle}
            className="focus:outline-hidden"
            aria-label={shown ? 'Hide password' : 'Show password'}
        >
            {shown ? (
                <EyeOff className="w-4 h-4 text-gray-400 hover:text-gray-600" />
            ) : (
                <Eye className="w-4 h-4 text-gray-400 hover:text-gray-600" />
            )}
        </button>
    );
}
