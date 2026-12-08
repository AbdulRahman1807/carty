# frozen_string_literal: true

module Api
  module V1
    # The store's About and FAQ pages as shoppers read them: only what has been written.
    class StorePagesController < ApplicationController
      allow_unauthenticated_access
      before_action :refuse_draft_store

      # GET /api/v1/store_pages
      def index
        pages = StorePage.where(org_id: current_store.id).index_by(&:slug)
        about = pages["about"]
        faq = pages["faq"]
        render_success({ about: (about.body if about&.content?), faq: faq&.content? ? faq.entries : [] })
      end
    end
  end
end
