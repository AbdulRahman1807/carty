# frozen_string_literal: true

require_relative "embedding_provider"
require_relative "errors"

module Ai
  # Embeddings computed inside the app with an open-source sentence-embedding model, run on
  # ONNX Runtime through the informers gem: no external API, no per-request cost, and product
  # data never leaves the server.
  #
  # Default model: intfloat/multilingual-e5-small (384 dimensions, ~100 languages, so Hindi and
  # Hinglish queries work as well as English). E5 models are trained with a role prefix:
  # "query: " for what the shopper typed, "passage: " for the product text being indexed.
  #
  # The model files (~470 MB) are downloaded from Hugging Face on first use into
  # EMBEDDING_MODEL_CACHE (a Docker volume in development and production); set
  # INFORMERS_OFFLINE=1 to forbid downloads once they are cached.
  class LocalEmbeddingProvider < EmbeddingProvider
    DEFAULT_MODEL = "intfloat/multilingual-e5-small"
    DEFAULT_DIMENSIONS = 384
    PREFIXES = { query: "query: ", document: "passage: " }.freeze
    MAX_INPUT_CHARS = 2000 # the model reads at most 512 tokens; longer text is truncated anyway

    LOAD_LOCK = Mutex.new
    PIPELINES = {} # model id => loaded pipeline, shared by every thread in the process

    attr_reader :model, :dimensions

    def initialize(model: nil, dimensions: nil, cache_dir: nil)
      super()
      cfg = defined?(::Ai.configuration) ? ::Ai.configuration : nil
      @model = model.presence || (cfg&.embedding_provider == "local" ? cfg.embedding_model : nil) || DEFAULT_MODEL
      @dimensions = dimensions || DEFAULT_DIMENSIONS
      @cache_dir = cache_dir.presence || ENV["EMBEDDING_MODEL_CACHE"].presence
    end

    def model_id
      @model
    end

    # E5 similarities are compressed into a narrow band: the nearest product to a question the
    # store can answer is mostly 0.15-0.23 away, and to something it doesn't sell 0.17-0.24, so no
    # cut-off separates them. It favours recall, because a product missed here can't be recovered
    # later, while an unrelated one is dropped by the grounded answer, which recommends only
    # products that fit the question. Chosen on the dev queries of lib/ai_eval/retrieval by running
    # the whole assistant (answer model and guard included) at 0.19, 0.21 and 0.23: against 0.19,
    # hit@3 rose 0.07 at 0.21 and 0.10 at 0.23 (paired 95% intervals above zero), and not-sold
    # queries that got no recommendation stayed 15/16 at 0.19 and 0.23, 14/16 at 0.21.
    # (Retrieval alone, without the answer model, would abstain on far fewer of them.)
    def max_relevant_distance
      @model == DEFAULT_MODEL ? 0.23 : super
    end

    # input_type: :query for a shopper's search, :document for a product being indexed.
    def generate_embedding(text, input_type: :query)
      prefix = PREFIXES.fetch(input_type) { raise ArgumentError, "input_type must be :query or :document, got #{input_type.inspect}" }
      cleaned = text.to_s.strip
      raise ValidationError, "Cannot embed blank text" if cleaned.empty?

      vector = pipeline.("#{prefix}#{cleaned.slice(0, MAX_INPUT_CHARS)}", pooling: "mean", normalize: true)
      unless vector.is_a?(Array) && vector.length == @dimensions
        raise ValidationError, "Expected #{@dimensions} dimensions from #{@model}, got #{vector.respond_to?(:length) ? vector.length : vector.class}"
      end

      vector.map(&:to_f)
    rescue ValidationError, ArgumentError
      raise
    rescue StandardError => e
      raise EmbeddingError, "Local embedding model #{@model} failed: #{e.class}: #{e.message}"
    end

    private

    def pipeline
      PIPELINES[@model] || LOAD_LOCK.synchronize do
        PIPELINES[@model] ||= begin
          require "informers"
          Informers.cache_dir = @cache_dir if @cache_dir
          Informers.pipeline("embedding", @model)
        end
      end
    end
  end
end
