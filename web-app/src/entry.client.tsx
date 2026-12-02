import { startTransition, StrictMode } from "react";
import { hydrateRoot } from "react-dom/client";
import { HydratedRouter } from "react-router/dom";
import { reportableError } from "./lib/errorReporting";
import { reportError, setReporter } from "./lib/reportError";

// React Router's default client entry (`npx react-router reveal entry.client`), plus error
// reporting when the server rendered the store's DSN into the page (root.tsx). The SDK loads in
// its own chunk, alongside hydration; errors before it's ready are queued (lib/reportError.ts).
const dsn = document.querySelector<HTMLMetaElement>('meta[name="sentry-dsn"]')?.content;
if (dsn) {
  import("./lib/sentry.client")
    .then(({ startSentry }) => setReporter(startSentry(dsn)))
    .catch(() => setReporter(null));
} else {
  setReporter(null);
}

startTransition(() => {
  hydrateRoot(
    document,
    <StrictMode>
      <HydratedRouter
        onError={(error, { errorInfo }) => {
          const reportable = reportableError(error);
          if (reportable) reportError(reportable, errorInfo);
        }}
      />
    </StrictMode>,
  );
});
