# frozen_string_literal: true

module Ai
  # What the model's message claims that the store's data doesn't back.
  #
  # Product ids and cards always come from the database, but the sentence the model writes about
  # them is its own. This finds the claims a shopper would act on and that can be checked:
  #
  # - a rupee amount that is no price of the retrieved products (or a price limit the shopper
  #   asked for, "under 3000", which the reply may repeat; an amount the shopper merely mentions
  #   is not a price), and
  # - a promise the assistant has no source for: a discount or coupon, free shipping, a delivery
  #   time, a warranty or guarantee, a refund or return window, cash on delivery. These come from
  #   store policy, which the assistant never sees, so they pass only if the product's own text
  #   says the same, however the shopper worded the question.
  class ClaimCheck
    # A rupee amount: ₹1,299, Rs. 499, INR 2500, 799 rupees.
    AMOUNT = /(?:₹|Rs\.?|INR)\s?(\d[\d,]*(?:\.\d+)?)|(\d[\d,]*(?:\.\d+)?)\s?(?:rupees|rs\b)/i

    PROMISE = /
      \b\d{1,3}\s?%\s?(?:off|discount) | \bdiscounts?\b | \bcoupons?\b | \bpromo(?:\s?code)?s?\b | \boffer\s+code\b |
      \bfree\s+(?:shipping|delivery|returns?|gift)\b | \bcash\s+on\s+delivery\b | \bcod\b |
      \b(?:delivered|delivery|ships?|shipped|shipping|arrives?)\s+(?:in|within|by|on|tomorrow|today)\b |
      \bwarranty\b | \bguarantee[ds]?\b | \bmoney[- ]back\b | \brefunds?\b | \breturn\s+(?:policy|window)\b |
      \b\d+[- ]day\s+returns?\b | \bexchanges?\b
    /ix

    def self.call(message:, products:, price_limits: [])
      new(message, products, price_limits).call
    end

    def initialize(message, products, price_limits)
      @message = message.to_s
      @products = products
      @price_limits = Array(price_limits)
    end

    # Descriptions of the unsupported claims; empty when the message makes none.
    def call
      unknown_amounts.map { |amount| "amount #{amount.to_s('F')}" } + unsupported_promises.map { |phrase| "promise #{phrase.inspect}" }
    end

    private

    def unknown_amounts
      known = (@products.flat_map { |p| p.variants.flat_map { |v| [v.price, v.mrp] } } + @price_limits).compact.map(&:to_d)
      amounts_in(@message).reject { |amount| known.include?(amount) }.uniq
    end

    def amounts_in(text)
      text.scan(AMOUNT).flatten.compact.map { |raw| raw.delete(",").to_d }
    end

    def unsupported_promises
      catalogue_text = @products.map { |p| [p.name, p.description, p.product_attributes.map(&:value)].flatten.join(" ") }.join(" ").downcase
      @message.scan(PROMISE).reject { |phrase| catalogue_text.include?(phrase.downcase) }
    end
  end
end
