// web-app/src/components/chat/ChatInput.tsx
import React, { useState, useRef, useEffect } from 'react';
import { Send } from 'lucide-react';
import { CHAT_MAX_MESSAGE_LENGTH } from '../../api/chatService';
import { useStorefront } from '../../contexts/useStorefront';

interface ChatInputProps {
  onSendMessage: (message: string) => Promise<boolean>;
  isLoading: boolean;
  rateLimitCountdown: number;
}

export const ChatInput: React.FC<ChatInputProps> = ({
  onSendMessage,
  isLoading,
  rateLimitCountdown
}) => {
  const [text, setText] = useState('');
  const { chat_placeholder: placeholder } = useStorefront().config.wording;
  const inputRef = useRef<HTMLTextAreaElement>(null);

  // Focus input automatically on mount
  useEffect(() => {
    inputRef.current?.focus();
  }, []);

  const trimmed = text.trim();
  const isOverLimit = text.length > CHAT_MAX_MESSAGE_LENGTH;
  const isBlocked = !trimmed || isLoading || isOverLimit || rateLimitCountdown > 0;

  const handleSubmit = async (e?: React.FormEvent) => {
    if (e) e.preventDefault();
    if (isBlocked) return;

    const messageToSend = text;
    setText('');

    // Reset textarea height
    if (inputRef.current) {
      inputRef.current.style.height = 'auto';
    }

    const success = await onSendMessage(messageToSend);
    if (!success) {
      // Restore input text so user does not lose their typed message
      setText(messageToSend);
    }
  };

  const handleKeyDown = (e: React.KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === 'Enter' && !e.shiftKey) {
      e.preventDefault();
      handleSubmit();
    }
  };

  const handleTextChange = (e: React.ChangeEvent<HTMLTextAreaElement>) => {
    setText(e.target.value);

    // Auto-grow textarea up to 120px
    const target = e.target;
    target.style.height = 'auto';
    target.style.height = `${Math.min(target.scrollHeight, 120)}px`;
  };

  return (
    <form
      onSubmit={handleSubmit}
      className="p-3 bg-white border-t border-neutral-200/90 flex flex-col gap-1.5"
    >
      <div className="relative flex items-end gap-2 bg-neutral-50 border border-neutral-200/90 focus-within:border-primary-500 focus-within:ring-2 focus-within:ring-primary-500/20 rounded-xl px-3 py-2 transition-all">
        <textarea
          ref={inputRef}
          rows={1}
          value={text}
          onChange={handleTextChange}
          onKeyDown={handleKeyDown}
          disabled={isLoading || rateLimitCountdown > 0}
          placeholder={
            rateLimitCountdown > 0
              ? `Throttled (${rateLimitCountdown}s)...`
              : placeholder
          }
          maxLength={CHAT_MAX_MESSAGE_LENGTH + 10}
          aria-label="Message to shopping assistant"
          id="carty-chat-input"
          className="w-full bg-transparent resize-none text-xs sm:text-sm text-neutral-900 placeholder:text-neutral-400 focus:outline-hidden max-h-[120px] leading-relaxed py-0.5 disabled:opacity-50"
        />

        <button
          type="submit"
          disabled={isBlocked}
          aria-label="Send message"
          id="carty-chat-send-btn"
          className="shrink-0 p-2 rounded-lg bg-primary-600 hover:bg-primary-700 active:scale-95 text-white disabled:bg-neutral-200 disabled:text-neutral-400 disabled:cursor-not-allowed transition-all"
        >
          {isLoading ? (
            <span className="w-4 h-4 border-2 border-white border-t-transparent rounded-full animate-spin block" />
          ) : (
            <Send className="w-4 h-4" />
          )}
        </button>
      </div>

      {/* Footer info: Character Counter & Disclaimer */}
      <div className="flex items-center justify-between px-1 text-[10px] text-neutral-400">
        <span>Press Enter to send</span>
        <span className={text.length > CHAT_MAX_MESSAGE_LENGTH ? 'text-error-600 font-bold' : ''}>
          {text.length}/{CHAT_MAX_MESSAGE_LENGTH}
        </span>
      </div>
    </form>
  );
};
