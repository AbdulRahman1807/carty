module Api
  module V1
    class CategoriesController < ApplicationController
      include Paginatable
      include Authorization
      include Crudable

      allow_unauthenticated_access only: %i[index show]
      before_action :refuse_draft_store, only: %i[index show]

      # In the order the store arranged them.
      def index
        authorize! :read, Category
        categories = paginate(scoped_collection.ordered)

        render_success(
          categories_response(categories),
          success_response_key
        )
      end

      def show
        authorize! :read, @resource
        super
      end

      def create
        authorize! :create, Category
        super
      end

      def update
        authorize! :update, @resource
        super
      end

      def destroy
        authorize! :destroy, @resource
        super
      end

      # PUT /api/v1/categories/reorder  { parent_id: (blank for the top level), ids: [...] }
      # Every category under that parent, once each, in their new order.
      def reorder
        authorize! :update, Category

        siblings = scoped_collection.where(parent_id: params[:parent_id].presence)
        ids = Array(params[:ids]).map(&:to_i)
        unless ids.any? && ids.uniq.size == ids.size && ids.sort == siblings.ids.sort
          return render_error("common.validation_error", "Send every category under this parent once, in the new order", :unprocessable_entity)
        end

        Category.transaction do
          # rubocop:disable Rails/SkipsModelValidations -- only positions change: one statement, no image re-validation
          siblings.update_all([ "position = array_position(ARRAY[?]::bigint[], id) - 1", ids ])
          # rubocop:enable Rails/SkipsModelValidations
          ActivityEvent.record!(action: "categories.reordered", actor: current_user, subject: current_store, store: current_store,
                                metadata: { order: siblings.ordered.pluck(:name) })
        end
        render_success({ data: CategoryBlueprint.render_as_json(siblings.ordered) })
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
      # Memoized, so the image is processed once.
      def resource_params
        return @resource_params if defined?(@resource_params)

        permitted = params.expect(category: [
          :name,
          :parent_id,
          :is_active,
          :image,
          :remove_image,
        ])
        # Upright, metadata-free and at most ImageUpload::MAX_DIMENSION pixels before it's stored.
        permitted[:image] = ImageUpload.normalize(permitted[:image]) if permitted[:image].present?
        @resource_params = permitted
      end

      # --------------------
      # Query scope
      # --------------------
      def scoped_collection
        target_org = current_store || Current.store
        return model_class.none if target_org.blank?

        scope = model_class.where(org_id: target_org.id)
        # Shoppers see only the categories that are switched on.
        store_team_member? ? scope : scope.where(is_active: true)
      end

      # By slug, or by id (the admin and old links).
      def set_resource
        @resource = scoped_collection.friendly.find(params.expect(:id))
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
          meta: pagination_meta(categories),
        }
      end

      def pagination_meta(collection)
        {
          current_page: collection.current_page,
          per_page: collection.per_page,
          total_pages: collection.total_pages,
          total_count: collection.total_entries,
        }
      end
    end
  end
end
