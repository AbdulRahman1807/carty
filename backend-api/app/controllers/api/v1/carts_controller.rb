module Api
  module V1
    class CartsController < ApplicationController
      # Guests keep their cart in the browser; the server still prices it for them.
      allow_unauthenticated_access only: [:summary]
      before_action :verify_storefront_open!, only: [:summary]

      def show
        cart = find_or_create_cart
        render_success(cart_json(cart))
      end

      def add_item
        cart = find_or_create_cart

        product = Product.where(org_id: cart.org_id).find_by(id: params[:product_id])
        return render_error("common.not_found", "Product not found", :not_found) unless product
        return render_error("common.operation_failed", "Product is not available for purchase", :unprocessable_entity) unless product.status == "active"

        variant_id = params[:product_variant_id]
        return render_error("common.validation_error", "Variant is required", :unprocessable_entity) unless variant_id

        variant = product.variants.find_by(id: variant_id)
        return render_error("common.not_found", "Variant not found", :not_found) unless variant
        return render_error("common.operation_failed", "Variant is not available for purchase", :unprocessable_entity) unless variant.is_active?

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

      # POST /api/v1/cart/reorder { order_id }: "Buy again" for one of the signed-in customer's orders.
      def reorder
        order = current_user.orders.find_by(id: params[:order_id])
        return render_error("common.not_found", "Order not found", :not_found) unless order

        cart = find_or_create_cart
        result = ReorderService.call(cart: cart, order: order)
        render_success({ cart: cart_json(cart.reload), added: result.added, skipped: result.skipped })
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
        # An empty list is a migration with nothing to move (it is recorded all the same).
        items = params[:items].blank? ? [] : line_items_param(params[:items])
        unless items
          return render_error("common.validation_error", "items must be a list of at most #{Order::MAX_LINES} lines", :unprocessable_entity)
        end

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
            migration_id: result.migration_id,
          })
        else
          render_error("common.operation_failed", result.error, result.status_code || :unprocessable_entity)
        end
      end

      def acknowledge_prices
        cart = find_or_create_cart
        cart.cart_items.includes(:product, :product_variant).find_each do |item|
          variant = item.product_variant
          product = item.product
          next unless product && variant && product.org_id == cart.org_id && variant.product_id == product.id

          server_price = variant.price
          if server_price.present?
            new_total = (server_price.to_d * item.quantity.to_i).round(2, BigDecimal::ROUND_HALF_UP)
            item.update_columns(price: server_price, total: new_total) # rubocop:disable Rails/SkipsModelValidations -- refreshes the saved line price only
          end
        end
        render_success(cart_json(cart.reload), nil, "Prices acknowledged and updated")
      end

      # POST /api/v1/cart/summary { items: [{ product_variant_id, quantity }] }
      # Prices a guest's cart (kept in the browser) the same way a signed-in cart is priced.
      def summary
        lines = params.fetch(:items, [])
        unless lines.is_a?(Array) && lines.size <= Order::MAX_LINES
          return render_error("common.validation_error", "items must be a list of at most #{Order::MAX_LINES} lines", :unprocessable_entity)
        end

        lines = lines.map { |line| line.respond_to?(:permit) ? line.permit(:product_variant_id, :quantity).to_h : {} }
        render_success(CartSummary.call(lines: lines, organization: current_store))
      end

      private

      # A draft store's catalogue is visible to its team only.
      def verify_storefront_open!
        return render_error("common.not_found", "Store not found", :not_found) unless current_store

        refuse_draft_store
      end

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
        items_payload = cart.cart_items.includes(:product, :product_variant).map do |item|
          variant = item.product_variant
          product = item.product

          current_price = variant&.price
          stored_price = item.price
          price_changed = current_price.present? && stored_price.present? && (current_price.to_d != stored_price.to_d)

          effective_price = current_price.presence || stored_price
          effective_total = (effective_price.to_d * item.quantity.to_i).round(2, BigDecimal::ROUND_HALF_UP)

          is_product_active = product&.status == "active"
          is_variant_active = variant.present? && variant.is_active?
          is_in_stock = variant.present? && variant.stock.to_i > 0
          is_available = is_product_active && is_variant_active && is_in_stock

          unavailable_reason =
            if !is_product_active
              "Product is no longer available"
            elsif !is_variant_active
              "Selected variant is no longer available"
            elsif !is_in_stock
              "Item is currently out of stock"
            end

          {
            id: item.id,
            product_id: item.product_id,
            product_variant_id: item.product_variant_id,
            product_name: product&.name,
            variant_name: variant&.name,
            quantity: item.quantity,
            price: effective_price.to_d,
            total: effective_total,
            price_changed: price_changed,
            previous_price: (price_changed ? stored_price.to_d : nil),
            is_available: is_available,
            unavailable_reason: unavailable_reason,
            image: (
              if product&.images&.attached?
                ResponsiveImage.new(product.images.attachments.first, :product).as_json[:thumbnail_url]
              end
            ),
          }
        end

        has_price_changes = items_payload.any? { |i| i[:price_changed] }
        has_unavailable_items = items_payload.any? { |i| !i[:is_available] }

        {
          id: cart.id,
          has_price_changes: has_price_changes,
          has_unavailable_items: has_unavailable_items,
          items: items_payload,
          summary: CartSummary.call(
            lines: items_payload.map { |i| { product_variant_id: i[:product_variant_id], quantity: i[:quantity] } },
            organization: cart.organization
          ),
        }
      end
    end
  end
end
