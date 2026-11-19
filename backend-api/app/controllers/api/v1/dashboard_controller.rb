module Api
  module V1
    class DashboardController < ApplicationController
      include Authorization
      include Crudable

      before_action :require_store_team!

      def index
        target_org = current_store || Current.store || Organization.current_store
        return render_error("common.bad_request", "Store context required", :bad_request) unless target_org

        render_success(
          {
            customers_count: target_org.users.active.customer.without_guest_checkout.count,
            products_count: target_org.products.count,
            orders_count: target_org.orders.count,
            categories_count: target_org.categories.count,
          },
          success_response_key
        )
      end
    end
  end
end
