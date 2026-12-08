# frozen_string_literal: true

require "json"

module Ai
  # Decides what a shopper is shown of the model's reply.
  #
  # The model is asked for JSON: what the message is about (intent), what to say, and which
  # retrieved products to recommend. Its words reach the shopper only where they are grounded
  # in the catalogue the store retrieved:
  #
  # - Recommended products must be ones that were retrieved; anything else is dropped.
  # - A reply that recommends nothing is the store's own wording for "not found". The model's
  #   own words are kept only for a short greeting or recap on a turn the interpreter judged to
  #   be small talk, and for a follow-up about products already shown (then those products are
  #   the grounding), so the assistant cannot be turned into a general chatbot by a model that
  #   ignores its instructions.
  # - A message about anything but shopping, or one about orders, shipping and returns (which
  #   the assistant has no data for), gets a fixed reply and no products.
  # - A reply that is not JSON is never passed on.
  #
  # The prompt tells the model the same rules; this is what holds when it doesn't follow them.
  class ChatOutputGuard
    INTENTS = %w[product_search smalltalk order_support off_topic].freeze
    MAX_MESSAGE_LENGTH = 1000
    MAX_SMALLTALK_LENGTH = 300
    MAX_FOLLOW_UP_PRODUCTS = 3

    REFUSAL = "I can only help with shopping in this store: finding products, comparing them and checking " \
              "what's available. What are you looking for?"
    NOT_FOUND = "I couldn't find that in our store. Try describing it another way, or tell me what you're " \
                "shopping for."
    ORDER_SUPPORT = "I can't look up or change orders, shipping or returns here. Please check your account's " \
                    "orders or contact the store."
    GREETING = "I'm the shopping assistant for this store. Tell me what you're looking for and I'll find it."
    FAILED = "Sorry, I couldn't put an answer together. Please try asking again."
    RECOMMENDATION = "Here are the best matches from our store:"

    Reply = Struct.new(:message, :recommended_ids, :intent, keyword_init: true)

    # conversational: the interpreter judged the message to be small talk, not a search.
    # referenced_ids: the products a follow-up ("is it in stock?") is about.
    def self.call(content:, retrieved_ids:, conversational: false, referenced_ids: [])
      new(content, retrieved_ids, conversational, referenced_ids).call
    end

    def initialize(content, retrieved_ids, conversational, referenced_ids)
      @content = content.to_s
      @retrieved_ids = retrieved_ids
      @conversational = conversational
      @referenced_ids = referenced_ids
    end

    def call
      parsed = parse
      return reply(FAILED, [], "failed") unless parsed

      intent = parsed["intent"].to_s.strip.downcase
      case intent
      when "off_topic" then reply(REFUSAL, [], intent)
      when "order_support" then reply(ORDER_SUPPORT, [], intent)
      else grounded_reply(parsed, intent.presence || "product_search")
      end
    end

    private

    def grounded_reply(parsed, intent)
      ids = recommended_ids(parsed["recommended_product_ids"])
      message = clean(parsed["message"])

      followed_up = @referenced_ids.select { |id| @retrieved_ids.include?(id) }.first(MAX_FOLLOW_UP_PRODUCTS)

      if ids.any?
        reply(message || RECOMMENDATION, ids, intent)
      elsif @conversational && intent == "smalltalk"
        reply(message && message.length <= MAX_SMALLTALK_LENGTH ? message : GREETING, [], intent)
      elsif followed_up.any? && message
        reply(message, followed_up, intent)
      elsif intent == "smalltalk"
        reply(GREETING, [], intent)
      else
        reply(NOT_FOUND, [], intent)
      end
    end

    def reply(message, ids, intent)
      Reply.new(message: message, recommended_ids: ids, intent: intent)
    end

    # The model's JSON, bare or in a code fence; nil for anything else.
    def parse
      text = @content.strip
      text = text.sub(/\A```(?:json)?\s*/i, "").sub(/\s*```\z/, "") if text.start_with?("```")
      parsed = JSON.parse(text)
      parsed.is_a?(Hash) ? parsed : nil
    rescue JSON::ParserError
      nil
    end

    def recommended_ids(raw)
      return [] unless raw.is_a?(Array)

      raw.filter_map { |id| Integer(id, exception: false) }.uniq.select { |id| @retrieved_ids.include?(id) }
    end

    # The model's message as plain text, or nil when it is empty or holds code.
    def clean(raw)
      text = raw.to_s.strip
      return nil if text.blank? || text.include?("```")

      text.slice(0, MAX_MESSAGE_LENGTH)
    end
  end
end
