# frozen_string_literal: true

module Api
  module V1
    module Admin
      # The couriers offered when marking an order shipped (config/couriers.yml). Choosing one
      # fills in the customer's tracking link from the tracking number.
      class CouriersController < ApplicationController
        include ResponseRenderingConcern

        before_action :require_store_team!

        # GET /api/v1/admin/couriers
        def index
          render_success(Courier.list.map(&:as_json))
        end
      end
    end
  end
end
