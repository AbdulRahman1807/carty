# frozen_string_literal: true

# Keeps the Typesense product index in step with the database. A product is synced by
# SyncProductSearchIndexJob when it changes; if that job was lost or gave up (Typesense was down,
# the index was restored from an older volume, a rebuild ran while products changed), search
# silently shows stale or missing products. This compares every indexed document with its product
# and queues a sync for products missing from the index, documents older than their product, and
# documents whose product is gone, and logs the counts. Runs hourly.
class ProductSearchReconcileJob < ApplicationJob
  queue_as :default

  # At most this many syncs are queued per run, so a large drift is worked off over several runs.
  MAX_QUEUED_PER_RUN = 500

  def perform(limit: MAX_QUEUED_PER_RUN)
    return unless ProductSearchIndex.enabled?

    indexed = indexed_versions
    unless indexed
      Rails.logger.warn("[ProductSearchReconcileJob] no index yet; run bin/rails search:reindex")
      return
    end

    missing, stale, gone = drift(indexed)
    to_queue = missing + stale + gone
    to_queue.first(limit).each { |id| SyncProductSearchIndexJob.perform_later(id) }
    Rails.logger.send(
      to_queue.empty? ? :info : :warn,
      "[ProductSearchReconcileJob] missing=#{missing.size} stale=#{stale.size} gone=#{gone.size} queued=#{[to_queue.size, limit].min}"
    )
  end

  private

  # Every document's id and indexed_at ({ id => indexed_at }), or nil when there is no index.
  def indexed_versions
    export = ProductSearchIndex.client.collections[ProductSearchIndex.collection_name].documents.export(include_fields: "id,indexed_at")
    export.to_s.each_line.filter_map do |line|
      next if line.blank?

      doc = JSON.parse(line)
      [doc["id"].to_i, doc["indexed_at"].to_i]
    end.to_h
  rescue Typesense::Error::ObjectNotFound
    nil
  end

  # [products not indexed, products indexed before their last change, documents with no product]
  def drift(indexed)
    indexed = indexed.dup
    missing = []
    stale = []
    Product.pluck(:id, :updated_at).each do |id, updated_at|
      version = indexed.delete(id)
      if version.nil?
        missing << id
      elsif version < (updated_at.to_f * 1000).to_i
        stale << id
      end
    end
    [missing, stale, indexed.keys]
  end
end
