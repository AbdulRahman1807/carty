import { createContext, useContext } from 'react';
import type { ChatMessage, ChatErrorType } from '../types/chat';

/** The shopping assistant's conversation (ChatProvider). */
export interface ChatContextType {
  messages: ChatMessage[];
  isOpen: boolean;
  isLoading: boolean;
  error: string | null;
  errorType: ChatErrorType | null;
  rateLimitCountdown: number;
  hasUnread: boolean;
  liveAnnouncement: string;
  openChat: () => void;
  closeChat: () => void;
  toggleChat: () => void;
  sendMessage: (content: string) => Promise<boolean>;
  retryLastMessage: () => Promise<boolean>;
  clearChat: () => void;
}

export const ChatContext = createContext<ChatContextType | undefined>(undefined);

export function useChat(): ChatContextType {
  const context = useContext(ChatContext);
  if (!context) {
    throw new Error('useChat must be used within a ChatProvider');
  }
  return context;
}
