# frozen_string_literal: true

module Api
  module V1
    # GET /api/v1/storefront/home: the announcement, banners and homepage sections (StorefrontHome).
    class StorefrontHomeController < ApplicationController
      allow_unauthenticated_access
      before_action :refuse_draft_store

      def show
        render_success(StorefrontHome.new(current_store).as_json)
      end
    end
  end
end
