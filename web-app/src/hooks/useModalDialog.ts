import { useEffect, useRef } from 'react';

// The dialogs open now, oldest first: only the last one answers the keyboard, so Escape in a
// confirmation opened from a window closes the confirmation, not the window.
const openDialogs: symbol[] = [];

const FOCUSABLE = 'a[href], button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])';

function focusableIn(container: HTMLElement): HTMLElement[] {
  return Array.from(container.querySelectorAll<HTMLElement>(FOCUSABLE)).filter((element) => element.getClientRects().length > 0);
}

// What stays reachable while a dialog is open besides the dialog itself: live regions, so the
// toasts a dialog's action shows are still announced.
const ALWAYS_REACHABLE = '[aria-live], .Toastify';

/**
 * Makes everything on the page inert except `keep` (and live regions): each element beside the
 * path from <body> down to a kept element, the way Radix's aria-hidden helper walks it. Inert
 * content can't be focused, clicked or read by assistive technology. Returns a function that
 * restores what this call made inert, and only that: under a nested dialog, what the outer one
 * made inert stays so.
 */
function makeOthersInert(keep: Element): () => void {
  const kept = [keep, ...Array.from(document.querySelectorAll(ALWAYS_REACHABLE))];
  const onPathToKept = new Set<Element>();
  for (const element of kept) {
    for (let node: Element | null = element; node && node !== document.body; node = node.parentElement) onPathToKept.add(node);
  }
  const madeInert: HTMLElement[] = [];
  const walk = (parent: Element) => {
    for (const child of Array.from(parent.children)) {
      if (kept.includes(child)) continue;
      if (onPathToKept.has(child)) {
        walk(child);
      } else if (child instanceof HTMLElement && !child.inert && !['SCRIPT', 'STYLE', 'LINK'].includes(child.tagName)) {
        child.inert = true;
        madeInert.push(child);
      }
    }
  };
  walk(document.body);
  return () => madeInert.forEach((element) => { element.inert = false; });
}

/** Tab and Shift+Tab go round the dialog's own controls (WAI-ARIA modal dialog pattern). */
function keepTabInside(event: KeyboardEvent, container: HTMLElement) {
  const focusable = focusableIn(container);
  if (focusable.length === 0) {
    event.preventDefault();
    container.focus();
    return;
  }
  const first = focusable[0];
  const last = focusable[focusable.length - 1];
  const active = document.activeElement;
  if (event.shiftKey && (active === first || active === container || !container.contains(active))) {
    event.preventDefault();
    last.focus();
  } else if (!event.shiftKey && (active === last || !container.contains(active))) {
    event.preventDefault();
    first.focus();
  }
}

/**
 * A modal dialog's keyboard and focus behaviour (WAI-ARIA modal dialog pattern), for the element
 * the returned ref is put on (give it tabIndex={-1}): while open, focus moves into it (to an
 * element marked data-autofocus, else the dialog), Tab stays inside, Escape calls onClose when
 * `closeOnEscape`, and the page behind doesn't scroll and is inert (screen readers can't reach
 * it either); the element marked data-modal-layer around the dialog (its backdrop and it) stays
 * live. Once closed, the page is restored and focus goes back to what had it before. onClose and closeOnEscape are read when used, so passing new ones doesn't move focus.
 */
export function useModalDialog<T extends HTMLElement>(isOpen: boolean, onClose: () => void, closeOnEscape = true) {
  const ref = useRef<T>(null);
  const latest = useRef({ onClose, closeOnEscape });
  useEffect(() => {
    latest.current = { onClose, closeOnEscape };
  });

  useEffect(() => {
    if (!isOpen) return undefined;
    const dialog = Symbol('dialog');
    openDialogs.push(dialog);
    const opener = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const originalOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';

    const container = ref.current;
    const restoreOthers = container ? makeOthersInert(container.closest('[data-modal-layer]') ?? container) : () => {};
    if (container && !container.contains(document.activeElement)) {
      (container.querySelector<HTMLElement>('[data-autofocus]') ?? container).focus();
    }

    const handleKeyDown = (event: KeyboardEvent) => {
      if (openDialogs[openDialogs.length - 1] !== dialog || !ref.current) return;
      if (event.key === 'Escape') {
        if (latest.current.closeOnEscape) latest.current.onClose();
      } else if (event.key === 'Tab') {
        keepTabInside(event, ref.current);
      }
    };
    document.addEventListener('keydown', handleKeyDown);

    return () => {
      document.removeEventListener('keydown', handleKeyDown);
      openDialogs.splice(openDialogs.indexOf(dialog), 1);
      restoreOthers();
      document.body.style.overflow = originalOverflow;
      if (opener?.isConnected) opener.focus();
    };
  }, [isOpen]);

  return ref;
}
