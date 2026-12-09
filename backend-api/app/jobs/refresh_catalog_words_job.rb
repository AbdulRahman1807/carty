# frozen_string_literal: true

# Rebuilds a store's catalogue vocabulary (catalog_words) for the shopping assistant's spell
# corrector. Queued, a minute later, when a store's product names, statuses or search terms change
# (Product.enqueue_catalog_words_refresh), and hourly with no store for every store with active
# products, which also catches changes whose job was lost. One run per store at a time.
class RefreshCatalogWordsJob < ApplicationJob
  queue_as :default

  if respond_to?(:limits_concurrency)
    limits_concurrency to: 1, key: ->(org_id = nil) { "catalog_words_#{org_id || 'all'}" }
  end

  def perform(org_id = nil)
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?

    if org_id
      words = ::Ai::CatalogVocabulary.refresh(org_id)
      Rails.logger.info("[RefreshCatalogWordsJob] org=#{org_id} words=#{words}")
    else
      Product.where(status: "active").distinct.pluck(:org_id).each { |id| self.class.perform_later(id) }
    end
  end
end
