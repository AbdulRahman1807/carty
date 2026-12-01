/**
 * Saving a file the API sent (a CSV export, a PDF invoice) to the user's computer.
 */

/** The file name in a Content-Disposition header (attachment; filename="x.pdf"), or the fallback. */
export function filenameFrom(contentDisposition: unknown, fallback: string): string {
    return String(contentDisposition ?? '').match(/filename="([^"]+)"/)?.[1] ?? fallback;
}

/** Starts the browser's download of a file held in memory. */
export function saveBlob(blob: Blob, filename: string): void {
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = filename;
    link.click();
    // Freed a little later: some browsers start the download after click() returns.
    setTimeout(() => URL.revokeObjectURL(url), 40_000);
}
