# frozen_string_literal: true

require "test_helper"

module Ai
  class ChatOutputGuardTest < ActiveSupport::TestCase
    def guard(reply, retrieved_ids: [1, 2, 3])
      content = reply.is_a?(String) ? reply : reply.to_json
      ChatOutputGuard.call(content: content, retrieved_ids: retrieved_ids)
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

    test "small talk keeps a short model reply and replaces a long or code-bearing one" do
      short = guard({ "intent" => "smalltalk", "message" => "Hello! What are you shopping for?" })
      assert_equal "Hello! What are you shopping for?", short.message

      long = guard({ "intent" => "smalltalk", "message" => "word " * 100 })
      assert_equal ChatOutputGuard::GREETING, long.message

      code = guard({ "intent" => "smalltalk", "message" => "```puts 1```" })
      assert_equal ChatOutputGuard::GREETING, code.message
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
  end
end
