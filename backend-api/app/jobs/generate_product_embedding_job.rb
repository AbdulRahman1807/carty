# frozen_string_literal: true

require_relative "../services/ai/errors"
require_relative "../services/ai/embedding_provider"

class GenerateProductEmbeddingJob < ApplicationJob
  queue_as :default

  # Prevent duplicate concurrent executions for the same product in Solid Queue
  if respond_to?(:limits_concurrency)
    limits_concurrency to: 1, key: ->(product_id, *_) { "product_embedding_#{product_id}" }
  end

  # Bounded retries for transient errors and rate limits with exponential backoff and jitter
  retry_on Ai::TransientError, Ai::RateLimitError, ActiveRecord::Deadlocked,
           attempts: 5,
           wait: :polynomially_longer,
           jitter: 0.15

  # Discard permanent errors to avoid toxic queue buildup
  discard_on Ai::AuthenticationError do |_job, error|
    Rails.logger.error("[GenerateProductEmbeddingJob] Permanent authentication failure: #{error.message}. Job discarded.")
  end

  discard_on Ai::ConfigurationError do |_job, error|
    Rails.logger.error("[GenerateProductEmbeddingJob] Configuration error: #{error.message}. Job discarded.")
  end

  discard_on Ai::ValidationError, ArgumentError do |_job, error|
    Rails.logger.error("[GenerateProductEmbeddingJob] Validation error: #{error.message}. Job discarded.")
  end

  discard_on ActiveRecord::RecordNotFound

  def perform(product_id, provider: nil)
    unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?
      Rails.logger.info("[GenerateProductEmbeddingJob] AI is disabled (AI_ENABLED=false). Skipping embedding generation for Product ##{product_id}.")
      return
    end

    product = Product.find_by(id: product_id)
    return unless product

    # Inactive or archived products are ineligible
    unless product.embedding_eligible?
      clean_ineligible_product(product)
      return
    end

    # Build canonical document and source hash
    canonical_doc = ::Ai::ProductDocumentBuilder.build(product)
    return if canonical_doc.blank?

    current_hash = ::Ai::ProductDocumentBuilder.source_hash_for_text(canonical_doc)
    return if current_hash.blank?

    # Resolve active embedding provider
    active_provider = provider || ::Ai::EmbeddingProvider.current

    # Idempotent skip: if already embedded with matching hash and model, do not make an external API call
    if product.embedding.present? &&
       product.embedding_source_hash == current_hash &&
       (product.embedding_model == active_provider.model_id) &&
       product.embedded_at.present?
      Rails.logger.info("[GenerateProductEmbeddingJob] Product ##{product.id} embedding already synced (hash: #{current_hash[0..7]}, model: #{active_provider.model_id}). Skipping API call.")
      return
    end

    # Request embedding from the configured or injected provider
    vector = active_provider.generate_embedding(canonical_doc, input_type: :document)

    # Validate vector before persisting
    expected = ::Ai.configuration.embedding_dimensions
    unless vector.is_a?(Array) && vector.length == expected && vector.all? { |v| v.is_a?(Numeric) && v.to_f.finite? }
      raise Ai::ValidationError, "Invalid vector: expected #{expected} finite numbers, got #{vector&.length}"
    end

    # Persist with row lock and re-verify source data to prevent stale overwrites
    product.with_lock do
      fresh_product = Product.find_by(id: product.id)
      return unless fresh_product

      unless fresh_product.embedding_eligible?
        clean_ineligible_product(fresh_product)
        return
      end

      fresh_doc = ::Ai::ProductDocumentBuilder.build(fresh_product)
      fresh_hash = ::Ai::ProductDocumentBuilder.source_hash_for_text(fresh_doc)

      if fresh_hash != current_hash
        # Product was modified while the embedding API call was in-flight.
        # NEVER save a vector with a mismatched hash. Re-enqueue a fresh job.
        Rails.logger.warn(
          "[GenerateProductEmbeddingJob] Product ##{product.id} changed in-flight " \
          "(expected hash #{current_hash[0..7]}, found #{fresh_hash&.[](0..7)}). Re-enqueueing fresh job."
        )
        self.class.perform_later(product.id)
        return
      end

      # Persist vector, source hash, model identity, and timestamp
      fresh_product.update_columns( # rubocop:disable Rails/SkipsModelValidations -- saving through callbacks would queue another embedding job
        embedding: vector,
        embedding_source_hash: current_hash,
        embedding_model: active_provider.model_id,
        embedded_at: Time.current
      )

      Rails.logger.info("[GenerateProductEmbeddingJob] Successfully embedded Product ##{product.id} with #{active_provider.model_id} (hash: #{current_hash[0..7]})")
    end
  end

  private

  def clean_ineligible_product(product)
    if product.embedding.present? || product.embedding_source_hash.present? || product.embedded_at.present? || product.embedding_model.present?
      product.update_columns(embedding: nil, embedding_source_hash: nil, embedded_at: nil, embedding_model: nil) # rubocop:disable Rails/SkipsModelValidations -- saving through callbacks would queue another embedding job
      Rails.logger.info("[GenerateProductEmbeddingJob] Cleared embedding for ineligible Product ##{product.id} (status: #{product.status})")
    end
  end
end
