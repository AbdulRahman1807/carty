// web-app/src/components/chat/ChatMessageList.tsx
import React, { useEffect, useRef } from 'react';
import { Sparkles, Bot, AlertTriangle, RefreshCw, Clock } from 'lucide-react';
import { ChatMessage } from '../../types/chat';
import { ChatProductCard } from './ChatProductCard';

interface ChatMessageListProps {
  messages: ChatMessage[];
  isLoading: boolean;
  rateLimitCountdown: number;
  onSendSuggestion: (text: string) => void;
  onRetry: () => void;
  onNavigateProduct?: () => void;
  storeName?: string;
}

const DEFAULT_SUGGESTIONS = [
  'Show me popular winter jackets',
  'Do you have hiking boots in stock?',
  'What are your return policies?',
  'Recommend gifts under $100'
];

export const ChatMessageList: React.FC<ChatMessageListProps> = ({
  messages,
  isLoading,
  rateLimitCountdown,
  onSendSuggestion,
  onRetry,
  onNavigateProduct,
  storeName = 'Carty'
}) => {
  const bottomRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    bottomRef.current?.scrollIntoView({ behavior: 'smooth' });
  }, [messages, isLoading, rateLimitCountdown]);

  const formatTime = (ts: number) => {
    try {
      return new Date(ts).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
    } catch {
      return '';
    }
  };

  return (
    <div className="flex-1 overflow-y-auto p-4 space-y-4 text-sm bg-neutral-50/50">
      {/* Empty State with Prompt Suggestions */}
      {messages.length === 0 && (
        <div className="flex flex-col items-center justify-center text-center py-6 px-2 space-y-4">
          <div className="w-12 h-12 bg-gradient-to-tr from-primary-600 to-accent-500 rounded-2xl flex items-center justify-center shadow-lg shadow-primary-500/20 text-white">
            <Sparkles className="w-6 h-6" />
          </div>

          <div className="space-y-1">
            <h3 className="font-semibold text-neutral-900 text-base">
              Welcome to {storeName}!
            </h3>
            <p className="text-xs text-neutral-500 max-w-xs leading-relaxed">
              I can help you discover products, verify real-time stock, and find the right gear from our catalog.
            </p>
          </div>

          <div className="w-full pt-2">
            <p className="text-[11px] font-medium text-neutral-400 uppercase tracking-wider mb-2 text-left">
              Suggested questions
            </p>
            <div className="flex flex-col gap-1.5">
              {DEFAULT_SUGGESTIONS.map((suggestion, idx) => (
                <button
                  key={idx}
                  type="button"
                  onClick={() => onSendSuggestion(suggestion)}
                  className="w-full text-left text-xs bg-white hover:bg-primary-50/70 hover:text-primary-700 text-neutral-700 border border-neutral-200/80 rounded-xl px-3 py-2 transition-all duration-150 flex items-center justify-between group"
                >
                  <span className="line-clamp-1">{suggestion}</span>
                  <span className="text-neutral-400 group-hover:text-primary-600 group-hover:translate-x-0.5 transition-all text-xs">
                    →
                  </span>
                </button>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* Message Stream */}
      {messages.map((msg) => {
        const isUser = msg.role === 'user';
        const hasProducts = msg.products && msg.products.length > 0;

        return (
          <div
            key={msg.id}
            className={`flex flex-col ${isUser ? 'items-end' : 'items-start'} space-y-1.5`}
          >
            {/* Bubble Header (Role / Time) */}
            <div className="flex items-center gap-1.5 text-[10px] text-neutral-400 px-1">
              {!isUser && (
                <span className="font-semibold text-neutral-600 flex items-center gap-1">
                  <Bot className="w-3 h-3 text-primary-600" />
                  {storeName} Assistant
                </span>
              )}
              <span>{formatTime(msg.timestamp)}</span>
            </div>

            {/* Bubble Body */}
            {msg.isError ? (
              <div className="bg-error-50 border border-error-200 text-error-800 rounded-2xl rounded-tl-sm px-4 py-3 max-w-[90%] text-xs space-y-2">
                <div className="flex items-start gap-2">
                  <AlertTriangle className="w-4 h-4 text-error-600 shrink-0 mt-0.5" />
                  <p className="leading-relaxed">{msg.content}</p>
                </div>

                {msg.errorType === 'rate_limit' && msg.retryAfterSeconds && (
                  <div className="flex items-center gap-1.5 text-[11px] font-medium text-error-700">
                    <Clock className="w-3.5 h-3.5" />
                    <span>Rate limit active: retry in {rateLimitCountdown || msg.retryAfterSeconds}s</span>
                  </div>
                )}

                {msg.errorType !== 'rate_limit' && (
                  <button
                    type="button"
                    onClick={onRetry}
                    className="inline-flex items-center gap-1 px-2.5 py-1 text-[11px] font-medium text-error-700 bg-white border border-error-300 rounded-lg hover:bg-error-100 transition-colors"
                  >
                    <RefreshCw className="w-3 h-3" />
                    Retry question
                  </button>
                )}
              </div>
            ) : isUser ? (
              <div className="bg-primary-600 text-white rounded-2xl rounded-tr-sm px-4 py-2.5 max-w-[85%] text-xs sm:text-sm leading-relaxed shadow-sm">
                {/* Standard React escaping safely renders text without HTML evaluation */}
                {msg.content}
              </div>
            ) : (
              <div className="bg-white border border-neutral-200/90 text-neutral-800 rounded-2xl rounded-tl-sm px-4 py-3 max-w-[92%] text-xs sm:text-sm leading-relaxed shadow-sm space-y-3">
                {/* Standard React text escaping: prevents XSS and prompt injection HTML evaluation */}
                <p className="whitespace-pre-wrap">{msg.content}</p>

                {/* Recommendations Grid */}
                {hasProducts && (
                  <div className="pt-2 border-t border-neutral-100 space-y-2">
                    <div className="flex items-center justify-between">
                      <span className="text-[11px] font-semibold text-neutral-500 uppercase tracking-wide">
                        Verified Catalog Items ({msg.products!.length})
                      </span>
                    </div>

                    <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5 pt-1">
                      {msg.products!.map((product) => (
                        <ChatProductCard
                          key={product.id}
                          product={product}
                          onNavigate={onNavigateProduct}
                        />
                      ))}
                    </div>
                  </div>
                )}
              </div>
            )}
          </div>
        );
      })}

      {/* Loading Indicator */}
      {isLoading && (
        <div className="flex flex-col items-start space-y-1.5">
          <div className="flex items-center gap-1.5 text-[10px] text-neutral-400 px-1">
            <span className="font-semibold text-neutral-600 flex items-center gap-1">
              <Bot className="w-3 h-3 text-primary-600" />
              {storeName} Assistant
            </span>
            <span>thinking...</span>
          </div>

          <div
            role="status"
            aria-label="Assistant is searching catalog"
            className="bg-white border border-neutral-200/80 rounded-2xl rounded-tl-sm px-4 py-3 shadow-sm flex items-center space-x-1.5"
          >
            <div className="w-2 h-2 bg-primary-500 rounded-full animate-bounce [animation-delay:-0.3s]" />
            <div className="w-2 h-2 bg-primary-500 rounded-full animate-bounce [animation-delay:-0.15s]" />
            <div className="w-2 h-2 bg-primary-500 rounded-full animate-bounce" />
            <span className="sr-only">Loading recommendation...</span>
          </div>
        </div>
      )}

      {/* Rate-limit active banner */}
      {rateLimitCountdown > 0 && (
        <div
          role="alert"
          className="bg-warning-50 border border-warning-200 text-warning-800 rounded-xl p-3 text-xs flex items-center justify-between"
        >
          <div className="flex items-center gap-2">
            <Clock className="w-4 h-4 text-warning-600 shrink-0" />
            <span>Throttled to protect service costs. Ready in <strong>{rateLimitCountdown}s</strong></span>
          </div>
        </div>
      )}

      <div ref={bottomRef} />
    </div>
  );
};
