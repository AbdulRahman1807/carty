module Api
  module V1
    class ProductVariantsController < ApplicationController
      include Authorization

      before_action :refuse_draft_store, only: [:index, :show]
      before_action :set_product
      before_action :set_variant, only: [:show, :update, :destroy]

      load_and_authorize_resource :product
      # The resource is named :variant, not :product_variant, so CanCanCan needs the class, and
      # parent: false so each action is authorized as itself (index, update, ...), not as :show.
      load_and_authorize_resource :variant, class: "ProductVariant", through: :product, parent: false

      def index
        render_success(ProductVariantBlueprint.render_as_hash(visible_variants))
      end

      def show
        render_success(ProductVariantBlueprint.render_as_hash(@variant))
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
        saved = ProductVariant.transaction do
          attributes = StockEdit.reconcile!(@product.variants, [variant_params.to_h.merge("id" => @variant.id)]).first.except("id")
          @variant.update(attributes) || raise(ActiveRecord::Rollback)
        end
        saved ? render_success(@variant, "common.updated") : render_record(@variant)
      rescue StockEdit::Conflict => e
        render_error("common.operation_failed", e.message, :conflict)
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

      # Shoppers see only products and variants on sale; the store team sees them all.
      def set_product
        target_org = current_store || Current.store
        scope = Product.accessible_by(current_ability)
        scope = scope.where(org_id: target_org.id) if target_org.present?
        scope = scope.where(status: "active") unless store_team_member?
        @product = scope.find(params.expect(:product_id))
      end

      def set_variant
        @variant = visible_variants.find(params.expect(:id))
      end

      def visible_variants
        store_team_member? ? @product.variants : @product.variants.where(is_active: true)
      end

      # The SKU is set when the variant is added and is not changed here.
      def variant_params
        params.expect(variant: [:name, :price, :mrp, :stock, :stock_was])
      end
    end
  end
end
