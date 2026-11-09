# frozen_string_literal: true

module Api
  module V1
    module Admin
      # GET /api/v1/admin/launch_checklist: what the store still needs before taking real orders.
      class LaunchChecklistController < ApplicationController
        include Authorization
        include ResponseRenderingConcern

        before_action :authorize_admin!

        def show
          store = current_user.organization || Organization.current_store
          items = LaunchChecklist.for(store, user: current_user)
          render_success({ ready: LaunchChecklist.ready?(items), items: items.map(&:as_json) }, nil, "Launch checklist")
        end

        private

        def authorize_admin!
          return if current_user.present? && current_user.admin?

          render json: { success: false, error: "Forbidden: Admin privileges required" }, status: :forbidden
        end
      end
    end
  end
end
