module Api
  module V1
    class CartsController < ApplicationController
      include ResponseRenderingConcern

      def show
        cart = find_or_create_cart
        render_success(cart_json(cart))
      end

      def add_item
        cart = find_or_create_cart

        product = Product.where(org_id: cart.org_id).find_by(id: params[:product_id])
        return render_error("common.not_found", "Product not found", :not_found) unless product

        variant_id = params[:product_variant_id]
        return render_error("common.validation_error", "Variant is required", :unprocessable_entity) unless variant_id

        variant = product.variants.find_by(id: variant_id)
        return render_error("common.not_found", "Variant not found", :not_found) unless variant

        return render_error("common.operation_failed", "Out of stock", :unprocessable_entity) if variant.stock <= 0

        qty = params[:quantity].to_i
        return render_error("common.validation_error", "Quantity must be >= 1", :unprocessable_entity) if qty < 1

        retries = 0
        begin
          cart.with_lock do
            cart.cart_items.reset if retries > 0
            item = cart.cart_items.find_or_initialize_by(
              product_id: product.id,
              product_variant_id: variant.id
            )

            new_quantity = (item.persisted? ? item.quantity : 0) + qty

            if new_quantity > variant.stock
              return render_error(
                "common.operation_failed",
                "Only #{variant.stock} items available",
                :unprocessable_entity
              )
            end

            item.quantity = new_quantity
            item.save!
          end
        rescue ActiveRecord::RecordNotUnique
          retries += 1
          retry if retries <= 1
          raise
        end

        render_success(cart_json(cart.reload))
      end

      def update_item
        cart = find_or_create_cart

        id = params[:id] || params[:item_id]
        item = cart.cart_items.find_by(id: id)
        return render_error("common.not_found", "Item not found", :not_found) unless item

        qty = params[:quantity].to_i
        return render_error("common.validation_error", "Quantity must be >= 1", :unprocessable_entity) if qty < 1

        variant = item.product_variant
        return render_error("common.operation_failed", "Variant missing", :unprocessable_entity) unless variant

        if qty > variant.stock
          return render_error(
            "common.operation_failed",
            "Only #{variant.stock} items available",
            :unprocessable_entity
          )
        end

        item.update!(quantity: qty)
        render_success(cart_json(cart.reload))
      end

      def remove_item
        cart = find_or_create_cart

        id = params[:id] || params[:item_id]
        item = cart.cart_items.find_by(id: id)
        return render_error("common.not_found", "Item not found", :not_found) unless item

        item.destroy
        render_success(cart_json(cart.reload))
      end

      def merge
        cart = find_or_create_cart
        migration_id = params[:migration_id].presence || request.headers["X-Cart-Migration-Id"].presence
        items = params[:items] || []

        result = CartMigrationService.migrate_guest_cart(
          cart: cart,
          items: items,
          migration_id: migration_id
        )

        if result.success
          render_success({
            cart: cart_json(result.cart),
            merged_items: result.merged_items,
            rejected_items: result.rejected_items,
            is_reused: result.is_reused,
            migration_id: result.migration_id
          })
        else
          render_error("common.operation_failed", result.error, result.status_code || :unprocessable_entity)
        end
      end

      private

      def find_or_create_cart
        cart = current_user.cart
        return cart if cart

        begin
          current_user.create_cart!(organization: current_user.organization)
        rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
          if e.is_a?(ActiveRecord::RecordInvalid) && !e.record.errors.of_kind?(:user_id, :taken)
            raise
          end

          current_user.association(:cart).reset
          canonical_cart = Cart.find_by!(user_id: current_user.id, org_id: current_user.org_id)
          current_user.association(:cart).target = canonical_cart
          canonical_cart
        end
      end

      def cart_json(cart)
        {
          id: cart.id,
          items: cart.cart_items.includes(:product, :product_variant).map do |item|
            {
              id: item.id,
              product_id: item.product_id,
              product_variant_id: item.product_variant_id,   # 🔥 THIS MUST EXIST
              product_name: item.product&.name,
              variant_name: item.product_variant&.name,
              quantity: item.quantity,
              price: item.price.to_f,
              total: item.total.to_f,
              image: (
                if item.product&.images&.attached?
                  rails_blob_path(item.product.images.first, only_path: true)
                end
              )
            }
          end
        }
      end
    end
  end
end
