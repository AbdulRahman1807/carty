# frozen_string_literal: true

require "test_helper"

module Ai
  class RateLimitRetryingLlmProviderTest < ActiveSupport::TestCase
    MESSAGES = [{ role: "user", content: "hi" }].freeze

    def flaky_provider(failures:, retry_after: 7)
      remaining = failures
      FakeLlmProvider.new(model_id: "model-a", default_response: { "message" => "ok" }.to_json).tap do |provider|
        provider.define_singleton_method(:chat_completion) do |**kwargs|
          raise RateLimitError.new("429", retry_after: retry_after) if (remaining -= 1) >= 0

          super(**kwargs)
        end
      end
    end

    test "waits as long as the provider says, then tries again" do
      provider = RateLimitRetryingLlmProvider.new(flaky_provider(failures: 2))
      waits = []
      response = provider.stub(:sleep, ->(seconds) { waits << seconds }) { provider.chat_completion(messages: MESSAGES) }

      assert_equal [9, 9], waits
      assert_equal({ "message" => "ok" }, JSON.parse(response.content))
    end

    test "waits a minute when the provider doesn't say how long" do
      provider = RateLimitRetryingLlmProvider.new(flaky_provider(failures: 1, retry_after: nil))
      waits = []
      provider.stub(:sleep, ->(seconds) { waits << seconds }) { provider.chat_completion(messages: MESSAGES) }

      assert_equal [62], waits
    end

    test "gives up after the retries" do
      provider = RateLimitRetryingLlmProvider.new(flaky_provider(failures: 100), retries: 3)
      waits = []

      assert_raises(RateLimitError) { provider.stub(:sleep, ->(seconds) { waits << seconds }) { provider.chat_completion(messages: MESSAGES) } }
      assert_equal 3, waits.size
    end

    test "other errors are not retried, and the model is the wrapped one's" do
      failing = FakeLlmProvider.new(model_id: "model-a")
      failing.define_singleton_method(:chat_completion) { |**| raise ValidationError, "boom" }
      provider = RateLimitRetryingLlmProvider.new(failing)

      assert_raises(ValidationError) { provider.chat_completion(messages: MESSAGES) }
      assert_equal "model-a", provider.model_id
    end
  end
end
