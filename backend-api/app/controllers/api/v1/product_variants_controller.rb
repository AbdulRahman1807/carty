module Api
  module V1
    class ProductVariantsController < ApplicationController
      include Authorization

      before_action :set_product
      before_action :set_variant, only: [:show, :update, :destroy]

      load_and_authorize_resource :product
      # The resource is named :variant, not :product_variant, so CanCanCan needs the class, and
      # parent: false so each action is authorized as itself (index, update, ...), not as :show.
      load_and_authorize_resource :variant, class: "ProductVariant", through: :product, parent: false

      def index
        render_success(@product.variants)
      end

      def show
        render_success(@variant)
      end

      def create
        variant = @product.variants.new(variant_params)

        if variant.save
          render_success(variant, "common.created", nil, :created)
        else
          render_record(variant)
        end
      end

      def update
        if @variant.update(variant_params)
          render_success(@variant, "common.updated")
        else
          render_record(@variant)
        end
      end

      def destroy
        @variant.destroy
        render_success(nil, "common.deleted")
      end

      private

      def set_product
        target_org = current_store || Current.store
        scope = Product.accessible_by(current_ability)
        scope = scope.where(org_id: target_org.id) if target_org.present?
        @product = scope.find(params.expect(:product_id))
      end

      def set_variant
        @variant = @product.variants.find(params.expect(:id))
      end

      def variant_params
        params.expect(variant: [:name, :price, :mrp, :stock])
      end
    end
  end
end
