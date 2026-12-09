# frozen_string_literal: true

require "json"
require_relative "claim_check"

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
  # - What the message claims is checked against the store's data (ClaimCheck): a price that is
  #   no product's, or a discount, delivery time, warranty or refund no product text mentions,
  #   replaces the message with a plain list of the recommended products.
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

    # "(ID 17)", "[id: 17]": the model quoting the catalogue's numbers at the shopper.
    PRODUCT_ID_MENTION = /\s*[(\[]\s*(?:product\s+)?id\s*[:#]?\s*\d+\s*[)\]]/i

    Reply = Struct.new(:message, :recommended_ids, :intent, keyword_init: true)

    # conversational: the interpreter judged the message to be small talk, not a search.
    # referenced_ids: the products a follow-up ("is it in stock?") is about.
    # products and price_limits: what ClaimCheck compares the message with.
    # order_question: the shopper's words are about orders, shipping or returns, so a model that
    # labelled them off topic still gets the pointer to the store, not the refusal.
    def self.call(content:, retrieved_ids:, conversational: false, referenced_ids: [], products: [], price_limits: [],
                  order_question: false)
      new(content, retrieved_ids, conversational, referenced_ids, products, price_limits, order_question).call
    end

    def initialize(content, retrieved_ids, conversational, referenced_ids, products, price_limits, order_question = false)
      @order_question = order_question
      @content = content.to_s
      @retrieved_ids = retrieved_ids
      @conversational = conversational
      @referenced_ids = referenced_ids
      @products = products
      @price_limits = price_limits
    end

    def call
      parsed = parse
      return reply(FAILED, [], "failed") unless parsed

      intent = parsed["intent"].to_s.strip.downcase
      case intent
      when "off_topic" then @order_question ? reply(ORDER_SUPPORT, [], "order_support") : reply(REFUSAL, [], intent)
      when "order_support" then reply(ORDER_SUPPORT, [], intent)
      else grounded_reply(parsed, intent.presence || "product_search")
      end
    end

    private

    def grounded_reply(parsed, intent)
      ids = recommended_ids(parsed["recommended_product_ids"])
      message = clean(parsed["message"])

      followed_up = @referenced_ids.select { |id| @retrieved_ids.include?(id) }.first(MAX_FOLLOW_UP_PRODUCTS)
      ids = named_in(message) if ids.empty? && %w[product_search].include?(intent)
      # "is it in stock?" is about a product the shopper was shown: its card stays, ahead of any
      # alternative the model offers instead.
      ids = (followed_up + ids).uniq if message && followed_up.any? && %w[product_search followup_detail compare].include?(intent)

      if ids.any?
        reply(checked(message, ids) || RECOMMENDATION, ids, intent)
      elsif @conversational && intent == "smalltalk"
        reply(message && message.length <= MAX_SMALLTALK_LENGTH ? checked(message, []) || GREETING : GREETING, [], intent)
      elsif followed_up.any? && message
        reply(checked(message, followed_up) || RECOMMENDATION, followed_up, intent)
      elsif intent == "smalltalk"
        reply(GREETING, [], intent)
      else
        reply(NOT_FOUND, [], intent)
      end
    end

    # Retrieved products the message names, for a model that wrote about them and forgot to list
    # them. A message naming no product brings no card.
    def named_in(message)
      return [] if message.nil?

      text = message.downcase
      @products.select { |product| product.name.present? && text.include?(product.name.downcase) }.map(&:id).first(MAX_FOLLOW_UP_PRODUCTS)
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
      text = raw.to_s.gsub(PRODUCT_ID_MENTION, "").strip
      return nil if text.blank? || text.include?("```")

      text.slice(0, MAX_MESSAGE_LENGTH)
    end

    # The message, or nil when it claims something the store's data doesn't back.
    def checked(message, ids)
      return nil if message.nil?

      shown = @products.select { |product| ids.include?(product.id) }
      claims = ClaimCheck.call(message: message, products: @products, price_limits: @price_limits)
      return message if claims.empty?

      Rails.logger.warn("[Ai::ChatOutputGuard] message dropped, unsupported claims: #{claims.join(', ')}")
      shown.any? ? "#{RECOMMENDATION} #{shown.map(&:name).to_sentence}." : nil
    end
  end
end
