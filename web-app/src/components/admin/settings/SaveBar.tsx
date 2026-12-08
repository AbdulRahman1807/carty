import { Save } from 'lucide-react';
import Button from '../../ui/Button';

interface Props {
  saving: boolean;
  onSave: () => void;
}

/** The Save button at the foot of a tab with a form. */
export default function SaveBar({ saving, onSave }: Props) {
  return (
    <div className="bg-white rounded-2xl p-4 sm:p-6 shadow-sm border border-neutral-200 flex items-center justify-between">
      <span className="text-xs sm:text-sm text-neutral-500">
        Changes will take effect immediately upon saving.
      </span>
      <Button
        onClick={onSave}
        disabled={saving}
        className="bg-gradient-to-r from-primary-600 to-accent-600 text-white font-semibold shadow-md"
      >
        <Save className="w-4 h-4 mr-2" />
        <span>{saving ? 'Saving...' : 'Save changes'}</span>
      </Button>
    </div>
  );
}
