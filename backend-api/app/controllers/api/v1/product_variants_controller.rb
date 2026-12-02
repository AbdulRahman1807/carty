module Api
  module V1
    class ProductVariantsController < ApplicationController
      include Authorization
      include ResponseRenderingConcern

      before_action :set_product
      before_action :set_variant, only: [:show, :update, :destroy]

      load_and_authorize_resource :product
      load_and_authorize_resource :variant, through: :product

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
          handle_response(variant)
        end
      end

      def update
        if @variant.update(variant_params)
          render_success(@variant, "common.updated")
        else
          handle_response(@variant)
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
