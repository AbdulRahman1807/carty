# frozen_string_literal: true

module Api
  module V1
    # The store's About and FAQ pages as shoppers read them: only what has been written.
    class StorePagesController < ApplicationController
      include ResponseRenderingConcern

      allow_unauthenticated_access
      before_action :refuse_draft_store

      # GET /api/v1/store_pages
      def index
        pages = StorePage.where(org_id: current_store.id).index_by(&:slug)
        about = pages["about"]
        faq = pages["faq"]
        render_success({ about: (about.body if about&.content?), faq: faq&.content? ? faq.entries : [] })
      end

      private

      def refuse_draft_store
        return unless current_store.draft? && !store_team_member?

        render json: { success: false, error: "Store is currently in draft mode and not open to the public" }, status: :forbidden
      end
    end
  end
end
