// web-app/src/components/chat/ChatPanel.tsx
import React, { useEffect, useRef } from 'react';
import { X, RotateCcw, Bot } from 'lucide-react';
import { useChat } from '../../contexts/ChatContext';
import { useStorefront } from '../../contexts/StorefrontContext';
import { ChatMessageList } from './ChatMessageList';
import { ChatInput } from './ChatInput';

interface ChatPanelProps {
  onClose: () => void;
  launcherRef?: React.RefObject<HTMLButtonElement | null>;
}

export const ChatPanel: React.FC<ChatPanelProps> = ({ onClose, launcherRef }) => {
  const {
    messages,
    isLoading,
    rateLimitCountdown,
    liveAnnouncement,
    sendMessage,
    retryLastMessage,
    clearChat
  } = useChat();

  const { config: storefrontConfig } = useStorefront();
  const storeName = storefrontConfig?.store_name || 'Carty';
  const panelRef = useRef<HTMLDivElement>(null);

  // Close on Escape key press and restore focus to launcher
  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.preventDefault();
        onClose();
        launcherRef?.current?.focus();
      }
    };

    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [onClose, launcherRef]);

  const handleClose = () => {
    onClose();
    launcherRef?.current?.focus();
  };

  return (
    <div
      ref={panelRef}
      role="region"
      aria-labelledby="carty-chat-header-title"
      id="carty-chat-panel"
      className="fixed z-50 flex flex-col bg-white border border-neutral-200/90 shadow-2xl overflow-hidden transition-all duration-200
        bottom-20 right-4 sm:right-6 w-[calc(100vw-2rem)] sm:w-[420px] h-[580px] max-h-[calc(100vh-6.5rem)] rounded-2xl
        max-xs:fixed max-xs:inset-0 max-xs:w-full max-xs:h-full max-xs:max-h-none max-xs:rounded-none"
    >
      {/* Screen Reader Live Announcement Region */}
      <div className="sr-only" aria-live="polite" aria-atomic="true">
        {liveAnnouncement}
      </div>

      {/* Header */}
      <header className="px-4 py-3 bg-white border-b border-neutral-100 flex items-center justify-between shadow-xs">
        <div className="flex items-center gap-2.5">
          <div className="relative">
            <div className="w-8 h-8 rounded-xl bg-gradient-to-tr from-primary-600 to-accent-500 flex items-center justify-center text-white shadow-sm">
              <Bot className="w-4 h-4" />
            </div>
            {/* Live indicator dot */}
            <span className="absolute -bottom-0.5 -right-0.5 w-2.5 h-2.5 bg-success-500 border-2 border-white rounded-full" />
          </div>

          <div>
            <h2 id="carty-chat-header-title" className="text-xs font-bold text-neutral-900 leading-tight">
              {storeName} Shopping Assistant
            </h2>
            <p className="text-[10px] text-neutral-400 font-medium">
              Grounded AI • Real-time Stock
            </p>
          </div>
        </div>

        {/* Header Actions */}
        <div className="flex items-center gap-1">
          {messages.length > 0 && (
            <button
              type="button"
              onClick={clearChat}
              aria-label="Start fresh conversation"
              title="Clear conversation"
              className="p-1.5 text-neutral-400 hover:text-neutral-700 hover:bg-neutral-100 rounded-lg transition-colors"
            >
              <RotateCcw className="w-3.5 h-3.5" />
            </button>
          )}

          <button
            type="button"
            onClick={handleClose}
            aria-label="Close shopping assistant"
            id="carty-chat-close-btn"
            className="p-1.5 text-neutral-400 hover:text-neutral-700 hover:bg-neutral-100 rounded-lg transition-colors"
          >
            <X className="w-4 h-4" />
          </button>
        </div>
      </header>

      {/* Conversation Area */}
      <ChatMessageList
        messages={messages}
        isLoading={isLoading}
        rateLimitCountdown={rateLimitCountdown}
        onSendSuggestion={sendMessage}
        onRetry={retryLastMessage}
        storeName={storeName}
      />

      {/* Input Area */}
      <ChatInput
        onSendMessage={sendMessage}
        isLoading={isLoading}
        rateLimitCountdown={rateLimitCountdown}
      />
    </div>
  );
};
