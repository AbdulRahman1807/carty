# frozen_string_literal: true

namespace :ai do
  namespace :embeddings do
    desc "Report the current embedding coverage and status of products"
    task status: :environment do
      target_model = ENV["TARGET_MODEL"].presence || (defined?(::Ai.configuration) ? ::Ai.configuration.embedding_model : nil) || "text-embedding-3-small"
      total_active = Product.where(status: "active").count
      embedded_synced = 0
      missing_embedding = 0
      mismatched_model = 0
      stale_embedding = 0

      Product.where(status: "active").includes(:category, :product_attributes, :variants).find_each do |product|
        if product.never_embedded?
          missing_embedding += 1
        elsif product.embedding_synced?(target_model)
          embedded_synced += 1
        elsif product.embedding.present? && product.embedding_model.present? && product.embedding_model != target_model
          mismatched_model += 1
        else
          stale_embedding += 1
        end
      end

      puts "=== Carty AI Product Embeddings Status ==="
      puts "Target model:            #{target_model}"
      puts "Total active products:   #{total_active}"
      puts "Synced embeddings:       #{embedded_synced} (#{(embedded_synced.to_f / [total_active, 1].max * 100).round(1)}%)"
      puts "Mismatched model:        #{mismatched_model}"
      puts "Missing embeddings:      #{missing_embedding}"
      puts "Stale hash embeddings:   #{stale_embedding}"
      puts "Ineligible with vectors: #{Product.where.not(status: 'active').where.not(embedding: nil).count}"
      puts "=========================================="
    end

    desc "Backfill product embeddings with cost controls, batch limits, and dry-run support"
    task backfill: :environment do
      target_model = ENV["TARGET_MODEL"].presence || (defined?(::Ai.configuration) ? ::Ai.configuration.embedding_model : nil) || "text-embedding-3-small"
      dry_run = ENV["DRY_RUN"].to_s.downcase.in?(%w[true 1 yes])
      force = ENV["FORCE"].to_s.downcase.in?(%w[true 1 yes])
      process_all = ENV["ALL"].to_s.downcase.in?(%w[true 1 yes])
      batch_size = (ENV["BATCH_SIZE"].presence || 25).to_i
      limit = process_all ? nil : (ENV["LIMIT"].presence || 50).to_i

      puts "=== Carty AI Product Embeddings Backfill ==="
      puts "Target Model: #{target_model}"
      puts "Mode:         #{dry_run ? 'DRY RUN (no jobs will be queued)' : 'REAL EXECUTION'}"
      puts "Force sync:   #{force ? 'YES (re-embed synced items)' : 'NO (skip already synced)'}"
      puts "Limit:        #{limit ? limit : 'UNLIMITED (ALL=true)'}"
      puts "Batch Size:   #{batch_size}"
      puts "============================================="

      stats = {
        examined: 0,
        eligible: 0,
        already_synced: 0,
        queued: 0,
        failed: 0,
      }

      scope = Product.where(status: "active").includes(:category, :product_attributes, :variants)
      scope = scope.limit(limit) if limit

      scope.find_in_batches(batch_size: batch_size) do |batch|
        batch.each do |product|
          stats[:examined] += 1

          unless product.embedding_eligible?
            next
          end

          stats[:eligible] += 1

          # Check if already synced with target model
          if !force && product.embedding_synced?(target_model)
            stats[:already_synced] += 1
            next
          end

          if dry_run
            stats[:queued] += 1
            puts "  [DRY RUN] Would enqueue Product ##{product.id} (#{product.name.slice(0, 40).strip}) - status: #{product.never_embedded? ? 'never embedded' : 'stale'}"
          else
            begin
              inline_mode = ENV["INLINE"].to_s.downcase.in?(%w[true 1 yes]) || ENV["PERFORM_NOW"].to_s.downcase.in?(%w[true 1 yes])
              if inline_mode
                GenerateProductEmbeddingJob.perform_now(product.id)
                stats[:queued] += 1
                puts "  [EMBEDDED] Processed Product ##{product.id} (#{product.name.slice(0, 40).strip})"
              else
                GenerateProductEmbeddingJob.perform_later(product.id)
                stats[:queued] += 1
                puts "  [QUEUED] Enqueued Product ##{product.id} (#{product.name.slice(0, 40).strip})"
              end
            rescue StandardError => e
              stats[:failed] += 1
              puts "  [ERROR] Failed to process Product ##{product.id}: #{e.message}"
            end
          end
        end

        break if limit && stats[:queued] >= limit
      end

      puts "---------------------------------------------"
      puts "Backfill complete."
      puts "  Examined:       #{stats[:examined]}"
      puts "  Eligible:       #{stats[:eligible]}"
      puts "  Already synced: #{stats[:already_synced]} (skipped)"
      puts "  Jobs queued:    #{stats[:queued]}"
      puts "  Errors:         #{stats[:failed]}"
      puts "============================================="
    end
  end
end
