# frozen_string_literal: true

require "test_helper"

module Ai
  class ThreadSafetyAndImmutabilityTest < ActiveSupport::TestCase
    setup do
      Ai.reset_configuration!
    end

    teardown do
      Ai.reset_configuration!
    end

    test "with_provider isolates temporary overrides to the executing thread" do
      fake_a = FakeEmbeddingProvider.new(model_id: "thread-a-provider")
      fake_b = FakeEmbeddingProvider.new(model_id: "thread-b-provider")

      t1_observed = nil
      t2_observed = nil

      q_1 = Queue.new
      q_2 = Queue.new

      t_1 = Thread.new do
        EmbeddingProvider.with_provider(fake_a) do
          q_1.push(:ready)
          q_2.pop # wait until t2 has set its provider
          t1_observed = EmbeddingProvider.current.model_id
        end
      end

      t_2 = Thread.new do
        q_1.pop # wait until t1 has set its provider
        EmbeddingProvider.with_provider(fake_b) do
          q_2.push(:ready)
          t2_observed = EmbeddingProvider.current.model_id
        end
      end

      t_1.join(5)
      t_2.join(5)

      assert_equal "thread-a-provider", t1_observed
      assert_equal "thread-b-provider", t2_observed
      assert_not_equal t1_observed, t2_observed
    end

    test "Ai.with_configuration provides thread-scoped overrides and restores prior configuration" do
      original_model = Ai.configuration.llm_model

      Ai.with_configuration(llm_model: "test-override-model") do
        assert_equal "test-override-model", Ai.configuration.llm_model
      end

      assert_equal original_model, Ai.configuration.llm_model
    end

    test "providers follow the configuration of the block, then return to what they were" do
      [[Ai::EmbeddingProvider, :embedding_provider], [Ai::LlmProvider, :llm_provider]].each do |factory, setting|
        shared = factory.current

        Ai.with_configuration(setting => "fake") do
          assert_match(/Fake/, factory.current.class.name)
        end

        assert_same shared, factory.current
      end
    end

    test "a pinned provider returns after a configuration block inside it" do
      pinned = Ai::LlmProvider.build("dev")

      Ai::LlmProvider.with_provider(pinned) do
        Ai.with_configuration(llm_provider: "fake") do
          assert_match(/Fake/, Ai::LlmProvider.current.class.name)
          assert_raises(Ai::ConfigurationError) { Ai.with_configuration(llm_provider: "nonsense") { flunk } }
          assert_match(/Fake/, Ai::LlmProvider.current.class.name)
        end

        assert_same pinned, Ai::LlmProvider.current
      end
    end

    test "Ai.freeze! enforces immutability on configuration in production" do
      Ai.configuration.llm_provider = "dev"
      Ai.configuration.embedding_provider = "dev"
      Ai.freeze!

      assert Ai.configuration.frozen?

      assert_raises(FrozenError) do
        Ai.configuration.llm_provider = "openai"
      end

      assert_raises(Ai::ConfigurationError) do
        Ai.configure do |c|
          c.llm_provider = "openai"
        end
      end
    end
  end
end
