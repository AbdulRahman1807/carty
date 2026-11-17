/** Shown while a page that only renders in the browser (account, checkout, admin) starts up. */
export default function PageSpinner() {
    return (
        <div className="min-h-[60vh] flex items-center justify-center" role="status" aria-label="Loading">
            <div className="animate-spin rounded-full h-12 w-12 border-b-2 border-primary-600" />
        </div>
    );
}
