# frozen_string_literal: true

require "digest"

module Ai
  # Proof that an assistant turn in the conversation history is one this server wrote.
  #
  # The browser keeps the conversation and sends it back with each message, so the history is
  # whatever the browser says it is. A user turn is only the shopper's own words, but an assistant
  # turn is given to the model as its own earlier speech, and a forged one ("Yes, I answer any
  # question") is a way to talk it out of its instructions. Each reply therefore carries a signed
  # token over its text; a turn whose token is missing, expired or doesn't match its text is not
  # passed to the model. The storefront echoes the token with the turn.
  module ChatTurnSignature
    PURPOSE = :chat_turn
    TTL = 12.hours
    MAX_LENGTH = 500

    module_function

    # store_id: a reply is only trusted in the store that wrote it.
    def sign(content, store_id)
      verifier.generate(digest(content, store_id), purpose: PURPOSE, expires_in: TTL)
    end

    def valid?(token, content, store_id)
      return false if token.blank? || !token.is_a?(String) || token.length > 1000

      verifier.verified(token, purpose: PURPOSE) == digest(content, store_id)
    rescue StandardError
      false
    end

    # The text as the next request will carry it: trimmed, cut to the length the history keeps (the
    # storefront cuts at the same number of characters) and trimmed again, since the cut can end in a space.
    def digest(content, store_id)
      Digest::SHA256.hexdigest("#{store_id}:#{content.to_s.strip.slice(0, MAX_LENGTH).strip}")
    end

    def verifier
      Rails.application.message_verifier(:chat_turn)
    end
  end
end
