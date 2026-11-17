# frozen_string_literal: true

module Api
  module V1
    # Collections as shoppers see them: active ones only, with their active products.
    class CollectionsController < ApplicationController
      include ResponseRenderingConcern
      include Paginatable

      allow_unauthenticated_access
      before_action :refuse_draft_store

      # GET /api/v1/collections
      def index
        collections = Collection.active.where(org_id: current_store.id).order(:name).with_attached_image
        render_success({ data: CollectionBlueprint.render_as_hash(collections) })
      end

      # GET /api/v1/collections/:slug?page=&per_page=
      def show
        collection = Collection.active.find_by(org_id: current_store.id, slug: params[:slug].to_s)
        return render_error("common.not_found", "Collection not found", :not_found) unless collection

        products = paginate(collection.products_scope)
        render_success(
          {
            collection: CollectionBlueprint.render_as_hash(collection),
            data: ProductBlueprint.render_as_hash(products),
            meta: pagination_meta(products),
          }
        )
      end

      private

      def refuse_draft_store
        return unless current_store.draft? && !store_team_member?

        render json: { success: false, error: "Store is currently in draft mode and not open to the public" }, status: :forbidden
      end
    end
  end
end
