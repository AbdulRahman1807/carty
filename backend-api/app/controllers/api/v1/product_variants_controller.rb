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
        variant = @product.variants.new(params.expect(variant: [:name, :sku, :price, :mrp, :stock]))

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
        # A product on sale keeps at least one variant (the rule Product checks when it is saved).
        if !@product.draft? && !@product.variants.where.not(id: @variant.id).exists?
          return render_error("common.operation_failed", "Product must have at least one variant", :unprocessable_entity)
        end

        # An ordered variant is kept (order_items: restrict_with_error), so say so instead of "deleted".
        if @variant.destroy
          render_success(nil, "common.deleted")
        else
          render_error("common.operation_failed", @variant.errors.full_messages, :unprocessable_entity)
        end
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

      # The SKU is set when the variant is added and is not changed here.
      def variant_params
        params.expect(variant: [:name, :price, :mrp, :stock])
      end
    end
  end
end
