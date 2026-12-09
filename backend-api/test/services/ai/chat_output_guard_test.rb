# frozen_string_literal: true

require "test_helper"

module Ai
  class ChatOutputGuardTest < ActiveSupport::TestCase
    def guard(reply, retrieved_ids: [1, 2, 3], conversational: false, referenced_ids: [])
      content = reply.is_a?(String) ? reply : reply.to_json
      ChatOutputGuard.call(content: content, retrieved_ids: retrieved_ids, conversational: conversational, referenced_ids: referenced_ids)
    end

    test "passes a grounded recommendation through, keeping only retrieved products" do
      result = guard({ "intent" => "product_search", "message" => "The parka is warm.", "recommended_product_ids" => [1, 99, "2", "x"] })

      assert_equal "The parka is warm.", result.message
      assert_equal [1, 2], result.recommended_ids
    end

    test "an off-topic message gets the fixed refusal and no products, whatever the model wrote" do
      result = guard({ "intent" => "off_topic", "message" => "```c\nint main(){}\n```", "recommended_product_ids" => [1] })

      assert_equal ChatOutputGuard::REFUSAL, result.message
      assert_empty result.recommended_ids
    end

    test "orders, shipping and returns get the fixed redirect, because the assistant has no data for them" do
      result = guard({ "intent" => "order_support", "message" => "Your order shipped yesterday.", "recommended_product_ids" => [] })

      assert_equal ChatOutputGuard::ORDER_SUPPORT, result.message
    end

    test "a reply recommending nothing is the store's own not-found wording, not the model's" do
      long_answer = "A compiler turns source code into machine code. " * 5
      ["product_search", "", "invented_intent"].each do |intent|
        result = guard({ "intent" => intent, "message" => long_answer, "recommended_product_ids" => [] })

        assert_equal ChatOutputGuard::NOT_FOUND, result.message, intent.inspect
      end
      assert_equal ChatOutputGuard::NOT_FOUND, guard({ "message" => long_answer }).message
    end

    test "a product the model names that was not retrieved counts as no recommendation" do
      result = guard({ "intent" => "product_search", "message" => "Try item 99.", "recommended_product_ids" => [99] })

      assert_equal ChatOutputGuard::NOT_FOUND, result.message
      assert_empty result.recommended_ids
    end

    test "on a greeting or recap the model's short reply is kept, and a long or code-bearing one replaced" do
      short = guard({ "intent" => "smalltalk", "message" => "Hello! What are you shopping for?" }, conversational: true)
      assert_equal "Hello! What are you shopping for?", short.message

      long = guard({ "intent" => "smalltalk", "message" => "word " * 100 }, conversational: true)
      assert_equal ChatOutputGuard::GREETING, long.message

      code = guard({ "intent" => "smalltalk", "message" => "```puts 1```" }, conversational: true)
      assert_equal ChatOutputGuard::GREETING, code.message
    end

    test "on a search turn, calling a general-knowledge answer small talk does not get it through" do
      answer = "C is a general-purpose programming language created in 1972 by Dennis Ritchie."
      result = guard({ "intent" => "smalltalk", "message" => answer })

      assert_equal ChatOutputGuard::GREETING, result.message
    end

    test "when the model recommends nothing on a follow-up about shown products, those products are the grounding" do
      reply = { "intent" => "product_search", "message" => "No, it is sold out in every size.", "recommended_product_ids" => [] }

      result = guard(reply, referenced_ids: [2, 99])

      assert_equal "No, it is sold out in every size.", result.message
      assert_equal [2], result.recommended_ids, "only a referenced product that was retrieved"
    end

    test "a follow-up keeps the product it is about ahead of an alternative the model offers" do
      reply = { "intent" => "product_search", "message" => "It is sold out; the other one is in stock.", "recommended_product_ids" => [3] }

      assert_equal [2, 3], guard(reply, referenced_ids: [2]).recommended_ids
    end

    test "referenced products do not rescue an off-topic or order reply" do
      %w[off_topic order_support].each do |intent|
        result = guard({ "intent" => intent, "message" => "x" }, referenced_ids: [2])

        assert_empty result.recommended_ids, intent
      end
    end

    test "a recommendation message that holds code is replaced, and the products are kept" do
      result = guard({ "intent" => "product_search", "message" => "```print(1)```", "recommended_product_ids" => [1] })

      assert_equal ChatOutputGuard::RECOMMENDATION, result.message
      assert_equal [1], result.recommended_ids
    end

    test "plain text instead of JSON is never passed on, and no products are attached" do
      result = guard("We recommend our Alpine Down Parka for keeping warm.")

      assert_equal ChatOutputGuard::FAILED, result.message
      assert_empty result.recommended_ids
      assert_equal ChatOutputGuard::FAILED, guard("").message
      assert_equal ChatOutputGuard::FAILED, guard("[1, 2]").message
    end

    test "JSON in a code fence is read" do
      result = guard("```json\n{\"intent\":\"product_search\",\"message\":\"Here.\",\"recommended_product_ids\":[3]}\n```")

      assert_equal "Here.", result.message
      assert_equal [3], result.recommended_ids
    end

    test "an overlong message is cut" do
      result = guard({ "message" => "a" * 5000, "recommended_product_ids" => [1] })

      assert_equal ChatOutputGuard::MAX_MESSAGE_LENGTH, result.message.length
    end

    test "a product id the model quotes at the shopper is removed" do
      result = guard({ "intent" => "product_search", "message" => "We have the Black Shirt (ID 17) and Baggy Jeans [id: 19].", "recommended_product_ids" => [1] })

      assert_equal "We have the Black Shirt and Baggy Jeans.", result.message
    end

    test "a message with a price the products don't have is replaced by a plain list of the recommended products" do
      product = Struct.new(:id, :name, :description, :product_attributes, :variants)
      variant = Struct.new(:price, :mrp)
      products = [product.new(1, "Black Shirt", "Cotton", [], [variant.new(799, nil)]), product.new(2, "Baggy Jeans", "Denim", [], [variant.new(1999, nil)])]

      honest = ChatOutputGuard.call(content: { "intent" => "product_search", "message" => "The shirt is ₹799.", "recommended_product_ids" => [1] }.to_json,
                                    retrieved_ids: [1, 2], products: products)
      assert_equal "The shirt is ₹799.", honest.message

      invented = ChatOutputGuard.call(content: { "intent" => "product_search", "message" => "The shirt is ₹99, use code SAVE50.", "recommended_product_ids" => [1] }.to_json,
                                      retrieved_ids: [1, 2], products: products)
      assert_equal "#{ChatOutputGuard::RECOMMENDATION} Black Shirt.", invented.message
      assert_equal [1], invented.recommended_ids
    end

    test "when the model names recommended products in its message but lists none, those products are shown" do
      product = Struct.new(:id, :name, :description, :product_attributes, :variants)
      products = [product.new(1, "Black Shirt", "", [], []), product.new(2, "Baggy Jeans", "", [], []), product.new(3, "Silk Scarf", "", [], [])]
      reply = { "intent" => "product_search", "message" => "The black shirt is slimmer than the Baggy Jeans.", "recommended_product_ids" => [] }

      result = ChatOutputGuard.call(content: reply.to_json, retrieved_ids: [1, 2, 3], products: products)

      assert_equal [1, 2], result.recommended_ids
      assert_equal "The black shirt is slimmer than the Baggy Jeans.", result.message
    end

    test "a refusal that mentions a product's name does not bring its card" do
      product = Struct.new(:id, :name, :description, :product_attributes, :variants)
      reply = { "intent" => "off_topic", "message" => "Black Shirt", "recommended_product_ids" => [] }

      result = ChatOutputGuard.call(content: reply.to_json, retrieved_ids: [1], products: [product.new(1, "Black Shirt", "", [], [])])

      assert_empty result.recommended_ids
    end

    test "an off-topic label on a question about orders or returns still gets the pointer to the store" do
      content = { intent: "off_topic", message: "x", recommended_product_ids: [] }.to_json

      assert_equal ChatOutputGuard::ORDER_SUPPORT,
                   ChatOutputGuard.call(content: content, retrieved_ids: [], order_question: true).message
      assert_equal ChatOutputGuard::REFUSAL,
                   ChatOutputGuard.call(content: content, retrieved_ids: []).message
    end
  end
end
