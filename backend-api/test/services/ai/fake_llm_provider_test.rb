# frozen_string_literal: true

require "test_helper"

module Ai
  class FakeLlmProviderTest < ActiveSupport::TestCase
    setup do
      @fake_llm = FakeLlmProvider.new
    end

    test "returns default json response when no responses are mapped" do
      res = @fake_llm.chat_completion(messages: [{ role: "user", content: "Hello" }])

      assert_instance_of LlmProvider::Response, res
      assert_equal "mock-gpt-4o-mini", res.model
      parsed = JSON.parse(res.content)
      assert_equal "Here are the recommended products based on your catalog search.", parsed["message"]
      assert_equal [], parsed["recommended_product_ids"]
      assert_equal 1, @fake_llm.call_count
    end

    test "matches response by substring in user message" do
      @fake_llm.record_response("running shoes", {
        "message" => "Found top running shoes!",
        "recommended_product_ids" => [42],
      })

      messages = [
        { role: "system", content: "System instructions" },
        { role: "user", content: "<catalog_context>...</catalog_context>\nCustomer question: where can I find running shoes?" },
      ]

      res = @fake_llm.chat_completion(messages: messages)
      parsed = JSON.parse(res.content)
      assert_equal "Found top running shoes!", parsed["message"]
      assert_equal [42], parsed["recommended_product_ids"]
    end

    test "matches response by regex pattern" do
      @fake_llm.record_response(/jacket|coat/i, {
        "message" => "Here are warm coats",
        "recommended_product_ids" => [99],
      })

      res = @fake_llm.chat_completion(messages: [{ role: "user", content: "I need a warm winter coat" }])
      parsed = JSON.parse(res.content)
      assert_equal [99], parsed["recommended_product_ids"]
    end

    test "raises injected error when error_to_raise is set" do
      @fake_llm.error_to_raise = RateLimitError.new("Injected rate limit")

      assert_raises RateLimitError do
        @fake_llm.chat_completion(messages: [{ role: "user", content: "test" }])
      end

      # Subsequent call succeeds because non-proc error is reset
      res = @fake_llm.chat_completion(messages: [{ role: "user", content: "test" }])
      assert_equal 2, @fake_llm.call_count
      assert_includes res.content, "recommended_product_ids"
    end

    test "raises ValidationError when messages array is empty" do
      assert_raises ValidationError do
        @fake_llm.chat_completion(messages: [])
      end
    end

    test "records call details and resets cleanly" do
      @fake_llm.chat_completion(
        messages: [{ role: "user", content: "first" }],
        max_tokens: 250,
        temperature: 0.5
      )

      assert_equal 1, @fake_llm.call_count
      call_data = @fake_llm.calls.first
      assert_equal 250, call_data[:max_tokens]
      assert_equal 0.5, call_data[:temperature]

      @fake_llm.reset!
      assert_equal 0, @fake_llm.call_count
      assert_empty @fake_llm.calls
    end
  end
end
