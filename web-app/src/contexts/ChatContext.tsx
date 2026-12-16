// web-app/src/contexts/ChatContext.tsx
import React, {
  useState,
  useCallback,
  useRef,
  useEffect,
  useMemo,
  useSyncExternalStore,
  type SetStateAction
} from 'react';
import {
  ChatMessage,
  ChatErrorType
} from '../types/chat';
import {
  sendChatMessage,
  CHAT_MAX_MESSAGE_LENGTH
} from '../api/chatService';
import { apiErrorMessage } from '../utils/apiError';
import { ChatContext, type ChatContextType } from './useChat';
import { useAuth } from './useAuth';

function generateMessageId(): string {
  return `msg_${Date.now()}_${Math.random().toString(36).substring(2, 8)}`;
}

const CHAT_SESSION_STORAGE_KEY = 'carty_chat_messages';

function readStoredConversation(): string | null {
  try {
    return sessionStorage.getItem(CHAT_SESSION_STORAGE_KEY);
  } catch {
    return null; // Ignore storage errors
  }
}

function parseConversation(raw: string | null): ChatMessage[] {
  try {
    const parsed = raw ? JSON.parse(raw) : null;
    if (Array.isArray(parsed)) return parsed;
  } catch {
    // A damaged copy: start afresh
  }
  return [];
}

const noSubscription = () => () => {};

export const ChatProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  // The conversation so far in this tab, from session storage: browser-only, so the server-rendered
  // page and the first client render have none. Once anything changes it, this tab's copy is used.
  const storedRaw = useSyncExternalStore(noSubscription, readStoredConversation, () => null);
  const stored = useMemo(() => parseConversation(storedRaw), [storedRaw]);
  const [edited, setEdited] = useState<ChatMessage[] | null>(null);
  const messages = edited ?? stored;
  const setMessages = useCallback((update: SetStateAction<ChatMessage[]>) => {
    setEdited((current) => {
      const base = current ?? parseConversation(readStoredConversation());
      return typeof update === 'function' ? update(base) : update;
    });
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
  }, [setMessages]);

  // Signing out ends the conversation: the next person on a shared computer doesn't read it.
  const { user } = useAuth();
  const wasSignedIn = useRef(false);
  useEffect(() => {
    if (wasSignedIn.current && !user) clearChat();
    wasSignedIn.current = Boolean(user);
  }, [user, clearChat]);

  // Synchronize messages with sessionStorage so conversation persists across page navigation
  // (only once changed here: the stored copy is what was read).
  useEffect(() => {
    if (edited === null) return;
    try {
      if (edited.length > 0) {
        sessionStorage.setItem(CHAT_SESSION_STORAGE_KEY, JSON.stringify(edited.slice(-20)));
      } else {
        sessionStorage.removeItem(CHAT_SESSION_STORAGE_KEY);
      }
    } catch {
      // Ignore storage errors
    }
  }, [edited]);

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
            replyToken: result.data.reply_token,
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
      } catch (err: unknown) {
        if (abortController.signal.aborted) {
          return false;
        }

        setIsLoading(false);
        const errMsg = apiErrorMessage(err, 'Network error occurred.');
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
    [messages, isLoading, isOpen, rateLimitCountdown, startCountdown, setMessages]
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
