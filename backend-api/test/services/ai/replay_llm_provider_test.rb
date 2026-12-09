# frozen_string_literal: true

require "test_helper"

module Ai
  class ReplayLlmProviderTest < ActiveSupport::TestCase
    setup do
      @path = Rails.root.join("tmp/replay-#{SecureRandom.hex(4)}.json").to_s
      @live = FakeLlmProvider.new(model_id: "model-a", default_response: { "message" => "ok", "recommended_product_ids" => [9000] }.to_json)
    end

    teardown do
      FileUtils.rm_f([@path, "#{@path}.tmp"])
    end

    def messages(product_id)
      [{ role: "system", content: "rules" },
       { role: "user", content: "<catalog_context>\nProduct ID: #{product_id}\nTitle: Linen Shirt\n</catalog_context>\n\nCustomer question: a shirt" },]
    end

    test "records a request the file has not seen, and answers it from the file afterwards" do
      provider = ReplayLlmProvider.new(path: @path, live: @live)
      provider.stable_ids = { 11 => 9000 }

      first = provider.chat_completion(messages: messages(11))
      again = ReplayLlmProvider.new(path: @path).tap { |p| p.stable_ids = { 11 => 9000 } }.chat_completion(messages: messages(11))

      assert_equal 1, @live.call_count
      assert_equal first.content, again.content
      assert_equal "model-a", again.model
    end

    test "gives the model stable numbers and turns its answer back into this run's ids" do
      provider = ReplayLlmProvider.new(path: @path, live: @live)
      provider.stable_ids = { 11 => 9000 }
      provider.chat_completion(messages: messages(11))

      assert_includes @live.calls.first[:messages].last[:content], "Product ID: 9000"

      other_run = ReplayLlmProvider.new(path: @path)
      other_run.stable_ids = { 4711 => 9000 }
      reply = JSON.parse(other_run.chat_completion(messages: messages(4711)).content)

      assert_equal [4711], reply["recommended_product_ids"]
    end

    test "a request that differs in anything else is not a recording" do
      provider = ReplayLlmProvider.new(path: @path, live: @live)
      provider.chat_completion(messages: messages(11))
      replay = ReplayLlmProvider.new(path: @path)

      assert_raises(ReplayLlmProvider::MissingRecording) { replay.chat_completion(messages: messages(11), temperature: 0.7) }
    end

    test "a recording run waits out a rate limit and tries again, and gives up after the retries" do
      failures = 1
      @live.define_singleton_method(:chat_completion) do |**kwargs|
        raise RateLimitError.new("429", retry_after: 7) if (failures -= 1) >= 0

        super(**kwargs)
      end
      provider = ReplayLlmProvider.new(path: @path, live: @live)
      waits = []
      provider.stub(:sleep, ->(seconds) { waits << seconds }) { provider.chat_completion(messages: messages(11)) }

      assert_equal [9], waits

      failures = 100
      assert_raises(RateLimitError) do
        provider.stub(:sleep, ->(_seconds) { nil }) { provider.chat_completion(messages: messages(12)) }
      end
    end

    test "without a live model, a request not in the file is an error" do
      assert_raises(ReplayLlmProvider::MissingRecording) { ReplayLlmProvider.new(path: @path).chat_completion(messages: messages(11)) }
    end

    test "will not mix another model's answers into the file" do
      ReplayLlmProvider.new(path: @path, live: @live).chat_completion(messages: messages(11))
      other = ReplayLlmProvider.new(path: @path, live: FakeLlmProvider.new(model_id: "model-b"))

      assert_raises(ReplayLlmProvider::MissingRecording) { other.chat_completion(messages: messages(12)) }
    end
  end
end
