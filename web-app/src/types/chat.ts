// web-app/src/types/chat.ts
// Type definitions for the Carty AI Shopping Assistant storefront integration

import type { ResponsiveImageData } from '../utils/images';

export interface ChatProductVariant {
  id: number | string;
  name: string;
  sku: string;
  price: number | string;
  stock: number;
  is_active?: boolean;
}

/** Product images in chat results are the API's responsive images. */
export type ChatProductImage = ResponsiveImageData;

export interface ChatProductCategory {
  id: number | string;
  name: string;
}

export interface ChatProductRecommendation {
  id: number | string;
  slug?: string;
  org_id?: number | string;
  name: string;
  description?: string;
  status?: string;
  category?: ChatProductCategory | null;
  variants?: ChatProductVariant[];
  images?: Array<ChatProductImage | string>;
}

export type ChatRole = 'user' | 'assistant' | 'system';

export type ChatErrorType =
  | 'rate_limit'
  | 'service_unavailable'
  | 'network'
  | 'validation'
  | 'store_not_found'
  | 'general';

export interface ChatMessage {
  id: string;
  role: ChatRole;
  content: string;
  timestamp: number;
  products?: ChatProductRecommendation[];
  hasMatches?: boolean;
  isError?: boolean;
  errorType?: ChatErrorType;
  retryAfterSeconds?: number;
  requestId?: string;
  /** Signed by the server for an assistant reply; sent back with the turn so it is trusted as history. */
  replyToken?: string;
}

export interface ChatApiRequestTurn {
  role: 'user' | 'assistant';
  content: string;
  product_ids?: number[];
  token?: string;
}

export interface ChatApiRequestPayload {
  message: string;
  messages?: ChatApiRequestTurn[];
}

export interface ChatApiResponseData {
  message: string;
  products: ChatProductRecommendation[];
  has_matches: boolean;
  reply_token?: string;
  request_id?: string;
}

export interface ChatApiResponse {
  success: boolean;
  data?: ChatApiResponseData;
  error?: string | Record<string, unknown>;
  message?: string;
}
