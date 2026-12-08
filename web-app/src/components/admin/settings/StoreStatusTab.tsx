import { CheckCircle, RotateCcw } from 'lucide-react';
import Button from '../../ui/Button';
import LaunchChecklistCard from '../LaunchChecklistCard';

interface Props {
  isPublished: boolean;
  isEmailVerified: boolean;
  publishing: boolean;
  onPublish: () => void;
  /** Asks to return the store to draft; the page confirms it first. */
  onRequestUnpublish: () => void;
}

/** Store status: whether the store is published, to publish it or return it to draft, and the launch checklist. */
export default function StoreStatusTab({ isPublished, isEmailVerified, publishing, onPublish, onRequestUnpublish }: Props) {
  return (
    <div className="space-y-6">
      <div className="bg-white rounded-2xl p-6 sm:p-8 shadow-sm border border-neutral-200/80 flex flex-col sm:flex-row sm:items-center justify-between gap-4">
        <div>
          <h2 className="text-lg font-bold text-neutral-900">{isPublished ? 'Your store is published' : 'Your store is in draft'}</h2>
          <p className="text-sm text-neutral-500 mt-1">
            {isPublished
              ? 'Customers can browse and place orders.'
              : 'The storefront isn\'t open to the public and orders are refused until you publish.'}
          </p>
          {!isPublished && !isEmailVerified && (
            <p className="text-xs text-amber-700 mt-2">Verify your email address to publish.</p>
          )}
        </div>
        {isPublished ? (
          <Button
            variant="outline"
            onClick={onRequestUnpublish}
            disabled={publishing}
            className="border-amber-300 text-amber-700 hover:bg-amber-50"
          >
            <RotateCcw className="w-4 h-4 mr-2" />
            <span>Return to draft</span>
          </Button>
        ) : (
          <Button
            onClick={onPublish}
            disabled={publishing || !isEmailVerified}
            className="bg-emerald-600 hover:bg-emerald-700 text-white shadow-md shadow-emerald-600/20"
          >
            <CheckCircle className="w-4 h-4 mr-2" />
            <span>{publishing ? 'Publishing...' : 'Publish store'}</span>
          </Button>
        )}
      </div>
      <LaunchChecklistCard />
    </div>
  );
}
