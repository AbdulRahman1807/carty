module Api
  module V1
    class CategoriesController < ApplicationController
      include Paginatable
      include Authorization
      include Crudable

      allow_unauthenticated_access only: %i[index show]
      load_and_authorize_resource


      def index
        categories = paginate(scoped_collection.includes(:products).order(updated_at: :desc))

        render_success(
          categories_response(categories),
          success_response_key
        )
      end

      private

      # --------------------
      # Model
      # --------------------
      def model_class
        Category
      end

      # --------------------
      # Strong params
      # --------------------
      def resource_params
        params.require(:category).permit(
          :name,
          :parent_id,
          :is_active,
          :sort_order,
          :image,
          :remove_image
        )
      end

      # --------------------
      # Query scope
      # --------------------
      def scoped_collection
        target_org = current_store || Current.store
        return model_class.none unless target_org.present?

        model_class.where(org_id: target_org.id)
      end

      # --------------------
      # Pagination helpers
      # --------------------

      # --------------------
      # Response helpers
      # --------------------
      def categories_response(categories)
        {
          data: CategoryBlueprint.render_as_json(categories),
          meta: pagination_meta(categories)
        }
      end

      def pagination_meta(collection)
        {
          current_page: collection.current_page,
          per_page: collection.per_page,
          total_pages: collection.total_pages,
          total_count: collection.total_entries
        }
      end
    end
  end
end
