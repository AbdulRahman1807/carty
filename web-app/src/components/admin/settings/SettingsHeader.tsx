import { Eye, ExternalLink, Save } from 'lucide-react';
import Button from '../../ui/Button';

interface Props {
  isPublished: boolean;
  /** Whether the open tab has a form to save. */
  isEditableTab: boolean;
  saving: boolean;
  onSave: () => void;
}

/** The page title, whether the store is published, a link to the store and the top Save button. */
export default function SettingsHeader({ isPublished, isEditableTab, saving, onSave }: Props) {
  return (
    <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 flex flex-col md:flex-row md:items-center justify-between gap-6">
      <div>
        <div className="flex items-center gap-3 mb-2">
          <h1 className="text-2xl sm:text-3xl font-extrabold text-neutral-900 tracking-tight">Settings</h1>
          <span
            className={`inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold ${
              isPublished
                ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
                : 'bg-amber-50 text-amber-700 border border-amber-200'
            }`}
          >
            <span className={`w-2 h-2 rounded-full ${isPublished ? 'bg-emerald-500' : 'bg-amber-500 animate-pulse'}`} />
            {isPublished ? 'Published' : 'Draft'}
          </span>
        </div>
        <p className="text-sm text-neutral-500">Store details, legal and tax, shipping, payments, your team, the activity log and store status.</p>
      </div>

      <div className="flex items-center flex-wrap gap-3">
        <a
          href="/"
          target="_blank"
          rel="noreferrer"
          className="inline-flex items-center gap-2 px-4 py-2.5 bg-neutral-100 hover:bg-neutral-200 text-neutral-700 text-sm font-semibold rounded-xl transition-colors border border-neutral-300"
        >
          <Eye className="w-4 h-4" />
          <span>View store</span>
          <ExternalLink className="w-3.5 h-3.5 opacity-60" />
        </a>
        {isEditableTab && (
          <Button
            onClick={onSave}
            disabled={saving}
            className="bg-gradient-to-r from-primary-600 to-accent-600 hover:opacity-95 text-white shadow-md"
          >
            <Save className="w-4 h-4 mr-2" />
            <span>{saving ? 'Saving...' : 'Save changes'}</span>
          </Button>
        )}
      </div>
    </div>
  );
}
