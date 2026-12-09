# frozen_string_literal: true

require "test_helper"
require_relative "../../../app/services/ai/local_embedding_provider"

module Ai
  # The model itself isn't loaded in tests (it's a ~470 MB download); a stand-in pipeline
  # records what the provider sends it.
  class LocalEmbeddingProviderTest < ActiveSupport::TestCase
    MODEL = "test/stub-e5"

    setup do
      @inputs = []
      inputs = @inputs
      LocalEmbeddingProvider::PIPELINES[MODEL] = lambda do |text, pooling:, normalize:|
        inputs << { text: text, pooling: pooling, normalize: normalize }
        Array.new(384) { 0.05 }
      end
      @provider = LocalEmbeddingProvider.new(model: MODEL)
    end

    teardown do
      LocalEmbeddingProvider::PIPELINES.delete(MODEL)
    end

    test "prefixes queries and documents the way E5 models were trained" do
      @provider.generate_embedding("running shoes", input_type: :query)
      @provider.generate_embedding("Running Shoes Pro. Lightweight trainers.", input_type: :document)

      assert_equal ["query: running shoes", "passage: Running Shoes Pro. Lightweight trainers."], @inputs.pluck(:text)
      assert(@inputs.all? { |input| input[:pooling] == "mean" && input[:normalize] })
    end

    test "returns a vector of the configured size" do
      vector = @provider.generate_embedding("kurta")

      assert_equal 384, vector.length
      assert(vector.all?(Float))
      assert_equal 384, @provider.dimensions
      assert_equal MODEL, @provider.model_id
    end

    test "rejects blank text and unknown input types" do
      assert_raises(ValidationError) { @provider.generate_embedding("   ") }
      assert_raises(ArgumentError) { @provider.generate_embedding("kurta", input_type: :passage) }
      assert_empty @inputs
    end

    test "rejects a vector of the wrong size" do
      LocalEmbeddingProvider::PIPELINES[MODEL] = ->(_text, **) { [0.1, 0.2] }

      error = assert_raises(ValidationError) { @provider.generate_embedding("kurta") }
      assert_match(/Expected 384 dimensions/, error.message)
    end

    test "reports a model failure as an embedding error" do
      LocalEmbeddingProvider::PIPELINES[MODEL] = ->(_text, **) { raise "ONNX runtime crashed" }

      error = assert_raises(EmbeddingError) { @provider.generate_embedding("kurta") }
      assert_match(/ONNX runtime crashed/, error.message)
    end

    test "uses its calibrated relevance cut-off for the default model only" do
      assert_equal 0.23, LocalEmbeddingProvider.new.max_relevant_distance
      assert_equal EmbeddingProvider::DEFAULT_MAX_RELEVANT_DISTANCE, @provider.max_relevant_distance
    end

    test "is the default embedding provider" do
      assert_equal "local", Configuration.new.send(:default_embedding_provider_from_env)
      assert_instance_of LocalEmbeddingProvider, EmbeddingProvider.build("local")
    end
  end
end
