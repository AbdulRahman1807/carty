// web-app/src/contexts/ChatContext.tsx
import React, {
  createContext,
  useContext,
  useState,
  useCallback,
  useRef,
  useEffect
} from 'react';
import {
  ChatMessage,
  ChatErrorType
} from '../types/chat';
import {
  sendChatMessage,
  CHAT_MAX_MESSAGE_LENGTH
} from '../api/chatService';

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

function generateMessageId(): string {
  return `msg_${Date.now()}_${Math.random().toString(36).substring(2, 8)}`;
}

const CHAT_SESSION_STORAGE_KEY = 'carty_chat_messages';

function loadInitialMessages(): ChatMessage[] {
  try {
    const raw = sessionStorage.getItem(CHAT_SESSION_STORAGE_KEY);
    if (raw) {
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed)) return parsed;
    }
  } catch {
    // Ignore storage errors
  }
  return [];
}

export const ChatProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  // Restored after mount: session storage only exists in the browser, and the server-rendered
  // page must match the first client render.
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  useEffect(() => {
    const stored = loadInitialMessages();
    if (stored.length) setMessages(stored);
  }, []);
  const [isOpen, setIsOpen] = useState(false);
  const [isLoading, setIsLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [errorType, setErrorType] = useState<ChatErrorType | null>(null);
  const [rateLimitCountdown, setRateLimitCountdown] = useState<number>(0);
  const [hasUnread, setHasUnread] = useState(false);
  const [liveAnnouncement, setLiveAnnouncement] = useState('');

  const lastUserMessageRef = useRef<string | null>(null);
  const activeAbortControllerRef = useRef<AbortController | null>(null);
  const rateLimitTimerRef = useRef<ReturnType<typeof setInterval> | null>(null);

  // Clear countdown interval on unmount
  useEffect(() => {
    return () => {
      if (rateLimitTimerRef.current) {
        clearInterval(rateLimitTimerRef.current);
      }
      if (activeAbortControllerRef.current) {
        activeAbortControllerRef.current.abort();
      }
    };
  }, []);

  // Handle countdown tick
  const startCountdown = useCallback((seconds: number) => {
    if (rateLimitTimerRef.current) {
      clearInterval(rateLimitTimerRef.current);
    }
    setRateLimitCountdown(seconds);

    rateLimitTimerRef.current = setInterval(() => {
      setRateLimitCountdown((prev) => {
        if (prev <= 1) {
          if (rateLimitTimerRef.current) clearInterval(rateLimitTimerRef.current);
          return 0;
        }
        return prev - 1;
      });
    }, 1000);
  }, []);

  const openChat = useCallback(() => {
    setIsOpen(true);
    setHasUnread(false);
  }, []);

  const closeChat = useCallback(() => {
    setIsOpen(false);
  }, []);

  const toggleChat = useCallback(() => {
    setIsOpen((prev) => {
      const next = !prev;
      if (next) setHasUnread(false);
      return next;
    });
  }, []);

  const clearChat = useCallback(() => {
    if (activeAbortControllerRef.current) {
      activeAbortControllerRef.current.abort();
      activeAbortControllerRef.current = null;
    }
    setIsLoading(false);
    setError(null);
    setErrorType(null);
    setMessages([]);
    lastUserMessageRef.current = null;
    sessionStorage.removeItem(CHAT_SESSION_STORAGE_KEY);
    setLiveAnnouncement('Conversation cleared.');
  }, []);

  // Synchronize messages with sessionStorage so conversation persists across page navigation
  useEffect(() => {
    try {
      if (messages.length > 0) {
        sessionStorage.setItem(CHAT_SESSION_STORAGE_KEY, JSON.stringify(messages.slice(-20)));
      } else {
        sessionStorage.removeItem(CHAT_SESSION_STORAGE_KEY);
      }
    } catch {
      // Ignore storage errors
    }
  }, [messages]);

  const sendMessage = useCallback(
    async (content: string): Promise<boolean> => {
      const trimmed = (content || '').trim();
      if (!trimmed) return false;

      if (trimmed.length > CHAT_MAX_MESSAGE_LENGTH) {
        setError(`Message exceeds limit of ${CHAT_MAX_MESSAGE_LENGTH} characters`);
        setErrorType('validation');
        return false;
      }

      if (rateLimitCountdown > 0) {
        setError(`Please wait ${rateLimitCountdown} seconds before sending another message.`);
        setErrorType('rate_limit');
        return false;
      }

      // Prevent duplicate submissions while in-flight
      if (isLoading) return false;

      // Cancel any prior in-flight request
      if (activeAbortControllerRef.current) {
        activeAbortControllerRef.current.abort();
      }
      const abortController = new AbortController();
      activeAbortControllerRef.current = abortController;

      const userMsg: ChatMessage = {
        id: generateMessageId(),
        role: 'user',
        content: trimmed,
        timestamp: Date.now()
      };

      lastUserMessageRef.current = trimmed;
      setError(null);
      setErrorType(null);
      setIsLoading(true);

      const priorHistory = messages;
      const currentMessages = [...priorHistory, userMsg];
      setMessages(currentMessages);

      try {
        const result = await sendChatMessage({
          message: trimmed,
          history: priorHistory,
          signal: abortController.signal
        });

        // Ensure this is still the active request
        if (activeAbortControllerRef.current !== abortController) {
          return false;
        }

        if (result.success && result.data) {
          const assistantMsg: ChatMessage = {
            id: generateMessageId(),
            role: 'assistant',
            content: result.data.message,
            timestamp: Date.now(),
            products: result.data.products || [],
            hasMatches: result.data.has_matches,
            requestId: result.data.request_id
          };

          setMessages((prev) => [...prev, assistantMsg]);
          setIsLoading(false);
          setLiveAnnouncement(result.data.message);

          if (!isOpen) {
            setHasUnread(true);
          }
          return true;
        } else {
          setIsLoading(false);
          setError(result.error || 'Failed to get answer');
          setErrorType(result.errorType || 'general');

          if (result.errorType === 'rate_limit' && result.retryAfterSeconds) {
            startCountdown(result.retryAfterSeconds);
          }

          const errorMsg: ChatMessage = {
            id: generateMessageId(),
            role: 'assistant',
            content: result.error || 'An error occurred while getting recommendations. Please try again.',
            timestamp: Date.now(),
            isError: true,
            errorType: result.errorType || 'general',
            retryAfterSeconds: result.retryAfterSeconds
          };

          setMessages((prev) => [...prev, errorMsg]);
          setLiveAnnouncement(`Error: ${result.error}`);
          return false;
        }
      } catch (err: any) {
        if (abortController.signal.aborted) {
          return false;
        }

        setIsLoading(false);
        const errMsg = err?.message || 'Network error occurred.';
        setError(errMsg);
        setErrorType('network');

        const errorMsg: ChatMessage = {
          id: generateMessageId(),
          role: 'assistant',
          content: errMsg,
          timestamp: Date.now(),
          isError: true,
          errorType: 'network'
        };

        setMessages((prev) => [...prev, errorMsg]);
        setLiveAnnouncement(`Error: ${errMsg}`);
        return false;
      } finally {
        if (activeAbortControllerRef.current === abortController) {
          activeAbortControllerRef.current = null;
        }
      }
    },
    [messages, isLoading, isOpen, rateLimitCountdown, startCountdown]
  );

  const retryLastMessage = useCallback(async (): Promise<boolean> => {
    if (!lastUserMessageRef.current || isLoading) return false;
    return sendMessage(lastUserMessageRef.current);
  }, [sendMessage, isLoading]);

  const value: ChatContextType = {
    messages,
    isOpen,
    isLoading,
    error,
    errorType,
    rateLimitCountdown,
    hasUnread,
    liveAnnouncement,
    openChat,
    closeChat,
    toggleChat,
    sendMessage,
    retryLastMessage,
    clearChat
  };

  return <ChatContext.Provider value={value}>{children}</ChatContext.Provider>;
};

export function useChat(): ChatContextType {
  const context = useContext(ChatContext);
  if (!context) {
    throw new Error('useChat must be used within a ChatProvider');
  }
  return context;
}
