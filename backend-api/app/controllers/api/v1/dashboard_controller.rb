module Api
  module V1
    class DashboardController < ApplicationController
      include Authorization
      include Crudable   # ✅ THIS WAS MISSING

      def index
        target_org = current_store || Current.store || Organization.current_store
        return render_error("common.bad_request", "Store context required", :bad_request) unless target_org

        render_success(
          {
            users_count: target_org.users.count,
            products_count: target_org.products.count,
            orders_count: target_org.orders.count,
            categories_count: target_org.categories.count
          },
          success_response_key
        )
      end
    end
  end
end