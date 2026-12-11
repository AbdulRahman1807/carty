# frozen_string_literal: true

module Api
  module V1
    # End-user AI Shopping Assistant API endpoint.
    # Exposes POST /api/v1/chat for grounded product discovery.
    class ChatController < ApplicationController
      # Seconds a shopper turned away by a full assistant (Ai::ChatCapacity) is asked to wait.
      BUSY_RETRY_AFTER = 10

      allow_unauthenticated_access only: [:create]
      before_action :refuse_draft_store

      def create
        unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?
          return render_error(nil, "AI Shopping Assistant is currently disabled.", :service_unavailable)
        end

        raw_message = params[:message]

        if raw_message.blank?
          return render_error(nil, "Message is required and cannot be blank", :bad_request)
        end

        message = raw_message.to_s.strip
        if message.length > Ai::ChatOrchestrationService::MAX_MESSAGE_LENGTH
          return render_error(nil, "Message exceeds maximum allowed length of #{Ai::ChatOrchestrationService::MAX_MESSAGE_LENGTH} characters",
                              :bad_request)
        end

        target_store = current_store
        if target_store.nil?
          return render_error("common.not_found", "Store context could not be resolved")
        end

        result = nil
        answered = Ai::ChatCapacity.run do
          result = Ai::ChatOrchestrationService.call(
            message: message,
            conversation_history: params[:messages] || [],
            organization: target_store
          )
        end
        unless answered
          response.set_header("Retry-After", BUSY_RETRY_AFTER.to_s)
          return render_error(nil, "The shopping assistant is busy right now. Please try again in a moment.", :service_unavailable)
        end

        if result.success?
          serialized_products = ProductBlueprint.render_as_json(result.products)

          render_success({
            message: result.message,
            products: serialized_products,
            has_matches: result.has_matches,
            reply_token: Ai::ChatTurnSignature.sign(result.message, target_store.id),
            request_id: request.request_id,
          })
        else
          handle_service_failure(result)
        end
      end

      private

      def handle_service_failure(result)
        case result.error_type
        when :missing_organization
          render_error("common.not_found", "Store not found")
        when :invalid_input
          render_error(nil, result.error, :bad_request)
        when :llm_provider_error, :retrieval_failed, :embedding_provider_error, :provider_error
          Rails.logger.error("[Ai::ChatController] Provider failure: #{result.error}")
          render_error(nil, "AI Shopping Assistant is temporarily unavailable. Please try again later.", :service_unavailable)
        else
          Rails.logger.error("[Ai::ChatController] Unexpected error: #{result.error}")
          render_error(nil, "An unexpected error occurred while processing your request.", :internal_server_error)
        end
      end
    end
  end
end
