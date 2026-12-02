import { Component, type ErrorInfo, type ReactNode } from 'react';
import { AlertTriangle, RotateCcw, Home } from 'lucide-react';
import { reportError } from '../../lib/reportError';

interface Props {
  children: ReactNode;
  fallback?: ReactNode;
}

interface State {
  hasError: boolean;
  error: Error | null;
  errorInfo: ErrorInfo | null;
}

/**
 * Global Error Boundary
 *
 * Catches runtime JavaScript errors anywhere in their child component tree,
 * logs the errors, and displays a graceful fallback UI instead of crashing
 * the whole application to a blank screen.
 *
 * Scope Note:
 * Error boundaries DO NOT catch:
 * - Errors inside event handlers (use try/catch)
 * - Asynchronous code (e.g. setTimeout or requestAnimationFrame callbacks)
 * - Server-side rendering / API request rejections (handled by TanStack Query / Axios interceptors)
 * - Errors thrown in the error boundary itself
 */
export class ErrorBoundary extends Component<Props, State> {
  public state: State = {
    hasError: false,
    error: null,
    errorInfo: null,
  };

  public static getDerivedStateFromError(error: Error): State {
    return {
      hasError: true,
      error,
      errorInfo: null,
    };
  }

  public componentDidCatch(error: Error, errorInfo: ErrorInfo) {
    this.state.errorInfo = errorInfo;
    try {
      this.setState({ errorInfo });
    } catch {
      // In isolated non-rendered test contexts
    }

    const isDev = Boolean(import.meta?.env?.DEV);

    // In development, log the full diagnostic trace to the console
    if (isDev) {
      console.error('[ErrorBoundary] Uncaught render error:', error);
      console.error('[ErrorBoundary] Component stack trace:', errorInfo.componentStack);
    } else {
      console.error('[ErrorBoundary] An unexpected runtime error occurred:', error.message);
    }
    // Sent only when error reporting is on (entry.client.tsx); otherwise this does nothing.
    reportError(error, errorInfo);
  }

  public handleReset = () => {
    this.state = {
      hasError: false,
      error: null,
      errorInfo: null,
    };
    try {
      this.setState({
        hasError: false,
        error: null,
        errorInfo: null,
      });
    } catch {
      // In isolated non-rendered test contexts
    }
  };

  private handleReload = () => {
    window.location.reload();
  };

  private handleNavigateHome = () => {
    window.location.href = '/';
  };

  public render() {
    if (this.state.hasError) {
      if (this.props.fallback) {
        return this.props.fallback;
      }

      const isDev = Boolean(import.meta?.env?.DEV);

      return (
        <div className="min-h-screen bg-neutral-900 text-neutral-100 flex items-center justify-center p-4">
          <div className="max-w-xl w-full bg-neutral-800 border border-neutral-700/80 rounded-2xl p-6 sm:p-8 shadow-2xl">
            <div className="w-14 h-14 rounded-2xl bg-amber-500/10 border border-amber-500/30 flex items-center justify-center mb-6 text-amber-400">
              <AlertTriangle className="w-7 h-7" />
            </div>

            <h1 className="text-2xl font-bold tracking-tight text-white mb-2">
              Something went wrong
            </h1>

            <p className="text-neutral-400 text-sm mb-6 leading-relaxed">
              We encountered an unexpected problem rendering this page. You can try refreshing
              the page or returning to the home store.
            </p>

            {/* Diagnostic information visible strictly in development */}
            {isDev && this.state.error && (
              <details className="mb-6 rounded-xl bg-neutral-950/80 border border-neutral-800 p-4 text-xs font-mono text-neutral-300 overflow-x-auto">
                <summary className="cursor-pointer font-semibold text-amber-400 select-none pb-2">
                  Diagnostic Information (Development Only)
                </summary>
                <div className="mt-2 text-rose-400 font-semibold">
                  {this.state.error.toString()}
                </div>
                {this.state.errorInfo?.componentStack && (
                  <pre className="mt-3 text-neutral-400 whitespace-pre-wrap text-[11px] leading-tight">
                    {this.state.errorInfo.componentStack}
                  </pre>
                )}
              </details>
            )}

            <div className="flex flex-col sm:flex-row gap-3">
              <button
                type="button"
                onClick={this.handleReload}
                className="inline-flex items-center justify-center gap-2 px-5 py-2.5 rounded-xl bg-indigo-600 hover:bg-indigo-500 text-white font-medium text-sm transition-colors shadow-sm cursor-pointer"
              >
                <RotateCcw className="w-4 h-4" />
                Reload Page
              </button>

              <button
                type="button"
                onClick={this.handleNavigateHome}
                className="inline-flex items-center justify-center gap-2 px-5 py-2.5 rounded-xl bg-neutral-700/60 hover:bg-neutral-700 text-neutral-200 font-medium text-sm transition-colors border border-neutral-600/60 cursor-pointer"
              >
                <Home className="w-4 h-4" />
                Return to Store
              </button>

              <button
                type="button"
                onClick={this.handleReset}
                className="inline-flex items-center justify-center px-4 py-2.5 rounded-xl text-neutral-400 hover:text-white font-medium text-sm transition-colors"
              >
                Dismiss
              </button>
            </div>
          </div>
        </div>
      );
    }

    return this.props.children;
  }
}

export default ErrorBoundary;
