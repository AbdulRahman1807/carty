# frozen_string_literal: true

require_relative "../../app/services/ai/configuration"

# Validate AI configuration on application startup.
# When AI is enabled: fails fast in production on incompatible configurations, and logs warnings in development.
# When AI is disabled: skips AI validation and external service initialization so core storefront boots reliably.
Rails.application.config.after_initialize do
  is_migration_or_asset_task = defined?(Rake) &&
                               Rake.respond_to?(:application) &&
                               Rake.application&.top_level_tasks&.any? { |t| t.include?("db:") || t.include?("assets:") }

  unless is_migration_or_asset_task
    if Ai.enabled?
      begin
        Ai.configuration.validate!
        Ai.freeze! if Rails.env.production?
        Rails.logger.info("[Ai::Configuration] AI/RAG services enabled (LLM: #{Ai.configuration.llm_provider}, Embeddings: #{Ai.configuration.embedding_provider}).")
      rescue Ai::ConfigurationError => e
        if Rails.env.production?
          raise e
        else
          Rails.logger.warn("[Ai::Configuration] Boot warning: #{e.message}")
        end
      end
    else
      Rails.logger.info("[Ai::Configuration] AI/RAG features disabled (AI_ENABLED=false). Core storefront, catalog, cart, and checkout services active.")
    end
  end
end
