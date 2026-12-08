# frozen_string_literal: true

require "test_helper"

module Ai
  class ClaimCheckTest < ActiveSupport::TestCase
    setup do
      org = organizations(:default)
      category = Category.create!(name: "Shirts", organization: org)
      @shirt = Product.create!(
        name: "Black Shirt", description: "Cotton shirt. Comes with a 1 year warranty.", status: "active", organization: org, category: category,
        variants_attributes: [{ name: "M", sku: "CC-1", price: 799, mrp: 999, stock: 5, is_active: true }]
      )
    end

    def claims(message, price_limits: [])
      ClaimCheck.call(message: message, products: [@shirt], price_limits: price_limits)
    end

    test "the products' own prices and MRPs are known amounts, in any common form" do
      ["It's ₹799.", "Rs. 799", "INR 799.00", "799 rupees", "₹999 MRP, now ₹799"].each do |message|
        assert_empty claims(message), message
      end
    end

    test "an amount that is no price of the products is a claim" do
      assert_equal ["amount 99.0"], claims("The shirt is ₹99 today.")
      assert_equal ["amount 1299.0"], claims("Only Rs. 1,299!")
    end

    test "a price limit the shopper asked for may be repeated back, but an amount they merely mention may not" do
      assert_empty claims("Yes, ₹799 is under your ₹3,000 budget.", price_limits: [3000])
      assert_not_empty claims("Yes, the shirt is ₹99.")
    end

    test "promises the assistant has no source for are claims" do
      ["Use coupon SAVE10 for 10% off.", "Free shipping on this one!", "It will be delivered within 2 days.",
       "Cash on delivery is available.", "You can return it with a full refund.", "Comes with a lifetime guarantee.",].each do |message|
        assert_not_empty claims(message), message
      end
    end

    test "a promise the product's own text makes is not a claim" do
      assert_empty claims("It comes with a 1 year warranty.")
    end

    test "ordinary descriptions make no claims" do
      assert_empty claims("The Black Shirt is slim fit cotton, in M. It's in stock.")
    end
  end
end
