# frozen_string_literal: true

module Api
  module V1
    # GET /api/v1/storefront/home: the announcement, banners and homepage sections (StorefrontHome).
    class StorefrontHomeController < ApplicationController
      include ResponseRenderingConcern

      allow_unauthenticated_access

      def show
        if current_store.draft? && !store_team_member?
          return render json: { success: false, error: "Store is currently in draft mode and not open to the public" }, status: :forbidden
        end

        render_success(StorefrontHome.new(current_store).as_json)
      end
    end
  end
end
