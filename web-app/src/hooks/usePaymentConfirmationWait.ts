import { useEffect, useState } from 'react';

const CHECK_EVERY_MS = 5_000;
const CHECK_FOR_MS = 2 * 60_000;

/**
 * While the bank confirms a payment, the order is read again every few seconds for a couple of
 * minutes, so the receipt turns to paid by itself. After that `gaveUp` is true and the page offers
 * to check again (`checkAgain`, which also starts another round). `refresh` must be stable.
 */
export function usePaymentConfirmationWait(waiting: boolean, refresh: () => Promise<void>) {
  const [round, setRound] = useState(0);
  const [gaveUpRound, setGaveUpRound] = useState<number | null>(null);

  useEffect(() => {
    if (!waiting) return undefined;
    const startedAt = Date.now();
    const timer = setInterval(() => {
      if (Date.now() - startedAt >= CHECK_FOR_MS) {
        clearInterval(timer);
        setGaveUpRound(round);
        return;
      }
      void refresh();
    }, CHECK_EVERY_MS);
    return () => clearInterval(timer);
  }, [waiting, refresh, round]);

  return {
    gaveUp: waiting && gaveUpRound === round,
    checkAgain: () => {
      void refresh();
      setRound((current) => current + 1);
    },
  };
}
