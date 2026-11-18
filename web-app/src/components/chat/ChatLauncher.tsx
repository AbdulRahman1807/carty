// web-app/src/components/chat/ChatLauncher.tsx
import { forwardRef } from 'react';
import { Sparkles, X } from 'lucide-react';
import { useChat } from '../../contexts/ChatContext';

interface ChatLauncherProps {
  onClick: () => void;
  /** Called when the shopper is about to open the chat (hover or keyboard focus). */
  onIntent?: () => void;
}

export const ChatLauncher = forwardRef<HTMLButtonElement, ChatLauncherProps>(
  ({ onClick, onIntent }, ref) => {
    const { isOpen, hasUnread } = useChat();

    return (
      <button
        ref={ref}
        type="button"
        onClick={onClick}
        onPointerEnter={onIntent}
        onFocus={onIntent}
        id="carty-chat-launcher"
        aria-label={isOpen ? 'Close AI Shopping Assistant' : 'Open AI Shopping Assistant'}
        aria-expanded={isOpen}
        aria-controls="carty-chat-panel"
        className="fixed bottom-6 right-6 z-40 w-14 h-14 rounded-2xl bg-gradient-to-tr from-primary-600 to-accent-600 text-white shadow-xl shadow-primary-600/30 hover:shadow-2xl hover:shadow-primary-600/40 hover:scale-105 active:scale-95 transition-all duration-200 flex items-center justify-center focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-primary-500/30"
      >
        {isOpen ? (
          <X className="w-6 h-6 transition-transform duration-200" />
        ) : (
          <div className="relative flex items-center justify-center">
            <Sparkles className="w-6 h-6 transition-transform duration-200" />
            {hasUnread && (
              <span className="absolute -top-1 -right-1 w-3.5 h-3.5 bg-accent-500 border-2 border-white rounded-full animate-pulse" />
            )}
          </div>
        )}
      </button>
    );
  }
);

ChatLauncher.displayName = 'ChatLauncher';
