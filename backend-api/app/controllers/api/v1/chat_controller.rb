# frozen_string_literal: true

module Api
  module V1
    # End-user AI Shopping Assistant API endpoint.
    # Exposes POST /api/v1/chat for grounded product discovery.
    class ChatController < ApplicationController
      allow_unauthenticated_access only: [:create]

      def create
        unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?
          return render json: {
            success: false,
            error: "AI Shopping Assistant is currently disabled.",
            code: "ai_disabled",
          }, status: :service_unavailable
        end

        raw_message = params[:message]

        if raw_message.blank?
          return render json: {
            success: false,
            error: "Message is required and cannot be blank",
          }, status: :bad_request
        end

        message = raw_message.to_s.strip
        if message.length > Ai::ChatOrchestrationService::MAX_MESSAGE_LENGTH
          return render json: {
            success: false,
            error: "Message exceeds maximum allowed length of #{Ai::ChatOrchestrationService::MAX_MESSAGE_LENGTH} characters",
          }, status: :bad_request
        end

        # Resolve store context (strictly enforced by StoreResolution concern)
        target_store = current_store
        if target_store.nil?
          return render json: {
            success: false,
            error: "Store context could not be resolved",
          }, status: :not_found
        end

        result = Ai::ChatOrchestrationService.call(
          message: message,
          conversation_history: params[:messages] || [],
          organization: target_store
        )

        if result.success?
          serialized_products = ProductBlueprint.render_as_json(result.products)

          render json: {
            success: true,
            data: {
              message: result.message,
              products: serialized_products,
              has_matches: result.has_matches,
              request_id: request.request_id,
            },
          }, status: :ok
        else
          handle_service_failure(result)
        end
      end

      private

      def handle_service_failure(result)
        case result.error_type
        when :missing_organization
          render json: { success: false, error: "Store not found" }, status: :not_found
        when :invalid_input
          render json: { success: false, error: result.error }, status: :bad_request
        when :llm_provider_error, :retrieval_failed, :embedding_provider_error, :provider_error
          Rails.logger.error("[Ai::ChatController] Provider failure: #{result.error}")
          render json: {
            success: false,
            error: "AI Shopping Assistant is temporarily unavailable. Please try again later.",
          }, status: :service_unavailable
        else
          Rails.logger.error("[Ai::ChatController] Unexpected error: #{result.error}")
          render json: {
            success: false,
            error: "An unexpected error occurred while processing your request.",
          }, status: :internal_server_error
        end
      end
    end
  end
end
