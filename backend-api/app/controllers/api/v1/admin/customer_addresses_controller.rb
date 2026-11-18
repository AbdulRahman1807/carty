# frozen_string_literal: true

module Api
  module V1
    module Admin
      # A customer's saved delivery addresses, for the store team creating an order for them.
      class CustomerAddressesController < ApplicationController
        include ResponseRenderingConcern

        before_action :require_store_team!

        # GET /api/v1/admin/customers/:customer_id/addresses
        def index
          customer = User.where(org_id: current_store.id, role: "customer").without_guest_checkout.find_by(id: params[:customer_id])
          return render_error("common.not_found", "Customer not found", :not_found) unless customer

          addresses = customer.addresses.order(is_default: :desc, updated_at: :desc)
          render_success(AddressBlueprint.render_as_hash(addresses))
        end
      end
    end
  end
end
