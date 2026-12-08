# frozen_string_literal: true

# Keeps the shopping assistant's product vectors in step with the catalogue. A vector is rebuilt
# when its product, attributes, variants or category change, by a job queued from the model
# callbacks; if that job is lost, dropped on a configuration error or never ran (the queue was down
# during an import), the product silently stops appearing in semantic search. This finds every
# active product whose vector is missing, out of date or from another model, queues a rebuild, and
# logs the counts so drift is visible. Runs hourly.
class EmbeddingFreshnessJob < ApplicationJob
  queue_as :default

  # At most this many rebuilds are queued per run, so a catalogue-wide model change is spread over
  # several runs instead of arriving as one burst of embedding work.
  MAX_QUEUED_PER_RUN = 200

  def perform(limit: MAX_QUEUED_PER_RUN)
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?

    model = ::Ai::EmbeddingProvider.current.model_id
    counts = Hash.new(0)
    to_queue = []

    Product.where(status: "active").includes(:category, :product_attributes, :variants).find_each do |product|
      counts[:active] += 1
      state = embedding_state(product, model)
      counts[state] += 1
      to_queue << product.id unless state == :synced
    end

    to_queue.first(limit).each { |id| GenerateProductEmbeddingJob.perform_later(id) }

    Rails.logger.send(
      to_queue.empty? ? :info : :warn,
      "[EmbeddingFreshnessJob] active=#{counts[:active]} synced=#{counts[:synced]} missing=#{counts[:missing]} " \
      "stale=#{counts[:stale]} other_model=#{counts[:other_model]} queued=#{[to_queue.size, limit].min} model=#{model}"
    )
  end

  private

  def embedding_state(product, model)
    if product.never_embedded? || product.embedding.blank?
      :missing
    elsif product.embedding_model != model
      :other_model
    elsif product.embedding_synced?(model)
      :synced
    else
      :stale
    end
  end
end
