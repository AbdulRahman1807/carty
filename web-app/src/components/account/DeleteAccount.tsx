import { useState } from 'react';
import { useNavigate } from 'react-router';
import { toast } from 'react-toastify/unstyled';
import { Trash2 } from 'lucide-react';
import { ROUTES } from '../../config/routes.constants';
import { useAuth } from '../../contexts/useAuth';
import { apiErrorMessage } from '../../utils/apiError';
import Button from '../ui/Button';
import Input from '../ui/Input';
import Modal from '../ui/Modal';

/**
 * Deleting the account, as the Privacy Policy describes: confirmed with the password. The server
 * removes the customer's personal data and ends every session; their orders stay, without it,
 * for the store's tax records.
 */
export default function DeleteAccount() {
  const { deleteAccount } = useAuth();
  const navigate = useNavigate();
  const [isOpen, setIsOpen] = useState(false);
  const [password, setPassword] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [deleting, setDeleting] = useState(false);

  const close = () => {
    if (deleting) return;
    setIsOpen(false);
    setPassword('');
    setError(null);
  };

  const confirm = async () => {
    if (!password) return;
    setDeleting(true);
    setError(null);
    try {
      await deleteAccount(password);
      toast.success('Your account has been deleted');
      navigate(ROUTES.HOME, { replace: true });
    } catch (err: unknown) {
      setError(apiErrorMessage(err, "Your account couldn't be deleted"));
      setDeleting(false);
    }
  };

  return (
    <div className="mt-6 bg-white border border-red-100 rounded-3xl shadow-lg shadow-neutral-200/40 px-6 sm:px-8 py-8 animate-fade-in">
      <h2 className="text-2xl font-display font-bold text-neutral-900">Delete account</h2>
      <p className="text-sm text-neutral-500 mt-1 mb-6">
        Removes your personal details, saved addresses, wishlist and reviews, and signs you out everywhere. This can't be undone.
      </p>
      <Button variant="danger" onClick={() => setIsOpen(true)} leftIcon={<Trash2 className="w-4 h-4" />}>
        Delete account
      </Button>

      <Modal
        isOpen={isOpen}
        onClose={close}
        title="Delete your account?"
        size="sm"
        footer={
          <div className="flex justify-end gap-2">
            <Button variant="outline" onClick={close} disabled={deleting}>Keep my account</Button>
            <Button variant="danger" onClick={confirm} disabled={!password} isLoading={deleting}>Delete my account</Button>
          </div>
        }
      >
        <div className="space-y-4 text-sm text-neutral-700">
          <p>
            Your name, email, phone number, saved addresses, wishlist and reviews are removed, and you're signed out
            everywhere. Your orders are kept for the store's tax records, without your personal details. This can't be undone.
          </p>
          <form onSubmit={(e) => { e.preventDefault(); confirm(); }}>
            <Input
              type="password"
              label="Password"
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              autoComplete="current-password"
              error={error ?? undefined}
            />
          </form>
        </div>
      </Modal>
    </div>
  );
}
