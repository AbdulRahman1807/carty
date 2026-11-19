// web-app/src/api/chatService.ts
import { apiClient } from './apiService';
import {
  ChatApiRequestPayload,
  ChatApiRequestTurn,
  ChatApiResponse,
  ChatApiResponseData,
  ChatErrorType,
  ChatMessage
} from '../types/chat';
import {
  getStoreSlugFromLocation,
  getPreviewStoreSlugFromLocation
} from '../utils/storeResolution';
import axios from 'axios';

export const CHAT_MAX_MESSAGE_LENGTH = 500;
export const CHAT_MAX_HISTORY_TURNS = 6;

export interface SendChatMessageParams {
  message: string;
  history?: ChatMessage[];
  signal?: AbortSignal;
}

export interface ChatServiceResult {
  success: boolean;
  data?: ChatApiResponseData;
  error?: string;
  errorType?: ChatErrorType;
  retryAfterSeconds?: number;
}

/**
 * Sanitizes recent conversation turns according to the backend RAG contract:
 * - Only user and assistant roles are permitted.
 * - History capped at 6 turns.
 * - Individual messages capped at 500 characters.
 */
export function sanitizeHistoryForApi(history: ChatMessage[] = []): ChatApiRequestTurn[] {
  if (!Array.isArray(history)) return [];

  const validRoles = new Set(['user', 'assistant']);

  return history
    .filter((turn) => validRoles.has(turn.role) && turn.content && !turn.isError)
    .slice(-CHAT_MAX_HISTORY_TURNS)
    .map((turn) => {
      const pIds =
        turn.role === 'assistant' && Array.isArray(turn.products) && turn.products.length > 0
          ? turn.products
              .map((p) => Number(p.id))
              .filter((id) => Number.isFinite(id) && id > 0)
          : undefined;

      return {
        role: turn.role as 'user' | 'assistant',
        content: turn.content.trim().slice(0, CHAT_MAX_MESSAGE_LENGTH),
        ...(pIds && pIds.length > 0 ? { product_ids: pIds } : {})
      };
    });
}

/**
 * Sends a chat message to the server-side RAG shopping assistant.
 * Handles store context, parameter bounds, timeout aborts, rate-limiting, and error mapping.
 */
export async function sendChatMessage({
  message,
  history = [],
  signal
}: SendChatMessageParams): Promise<ChatServiceResult> {
  const trimmed = (message || '').trim();

  if (!trimmed) {
    return {
      success: false,
      error: 'Message cannot be blank',
      errorType: 'validation'
    };
  }

  if (trimmed.length > CHAT_MAX_MESSAGE_LENGTH) {
    return {
      success: false,
      error: `Message exceeds maximum allowed length of ${CHAT_MAX_MESSAGE_LENGTH} characters`,
      errorType: 'validation'
    };
  }

  const sanitizedTurns = sanitizeHistoryForApi(history);

  const payload: ChatApiRequestPayload = {
    message: trimmed,
    ...(sanitizedTurns.length > 0 ? { messages: sanitizedTurns } : {})
  };

  // Build explicit store headers
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    'Accept': 'application/json'
  };

  const storeSlug = getStoreSlugFromLocation();
  if (storeSlug) {
    headers['X-Store-Slug'] = storeSlug;
    headers['X-Tenant-Slug'] = storeSlug;
  }

  const previewSlug = getPreviewStoreSlugFromLocation();
  if (previewSlug) {
    headers['X-Preview-Store-Slug'] = previewSlug;
    headers['X-Preview-Tenant-Slug'] = previewSlug;
  }

  try {
    const response = await apiClient.post<ChatApiResponse>('/chat', payload, {
      headers,
      signal,
      timeout: 25000
    });

    const responseData = response.data;

    if (responseData && responseData.success && responseData.data) {
      return {
        success: true,
        data: {
          message: responseData.data.message || 'Here are matching recommendations:',
          products: Array.isArray(responseData.data.products) ? responseData.data.products : [],
          has_matches: Boolean(responseData.data.has_matches),
          request_id: responseData.data.request_id
        }
      };
    }

    return {
      success: false,
      error: responseData?.message || (typeof responseData?.error === 'string' ? responseData.error : 'Unexpected response structure'),
      errorType: 'general'
    };
  } catch (err: unknown) {
    if (axios.isCancel(err) || (err instanceof Error && (err.name === 'CanceledError' || err.name === 'AbortError'))) {
      return {
        success: false,
        error: 'Request was cancelled',
        errorType: 'general'
      };
    }

    if (axios.isAxiosError<{ error?: string | { message?: string }; message?: string }>(err)) {
      const status = err.response?.status;
      const respData = err.response?.data;
      const serverError = respData?.error;
      const serverMessage = typeof serverError === 'string' ? serverError : serverError?.message;

      if (status === 429) {
        // Parse Retry-After header or default to 60s
        const rawRetry = err.response?.headers?.['retry-after'];
        const retrySeconds = rawRetry ? parseInt(rawRetry, 10) : 60;

        return {
          success: false,
          error: serverMessage || 'Too many questions asked in a short period. Please wait a moment.',
          errorType: 'rate_limit',
          retryAfterSeconds: Number.isFinite(retrySeconds) && retrySeconds > 0 ? retrySeconds : 60
        };
      }

      if (status === 503) {
        return {
          success: false,
          error: serverMessage || 'The AI Shopping Assistant is temporarily unavailable. Please try again later.',
          errorType: 'service_unavailable'
        };
      }

      if (status === 404) {
        return {
          success: false,
          error: serverMessage || 'Store catalog could not be found.',
          errorType: 'store_not_found'
        };
      }

      if (status === 400) {
        return {
          success: false,
          error: serverMessage || 'Invalid message format.',
          errorType: 'validation'
        };
      }

      return {
        success: false,
        error: serverMessage || respData?.message || 'Unable to complete your request at this time.',
        errorType: 'general'
      };
    }

    return {
      success: false,
      error: 'Network connectivity error. Please check your internet connection.',
      errorType: 'network'
    };
  }
}
