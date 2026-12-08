# app/services/cart_migration_service.rb
# frozen_string_literal: true

class CartMigrationService
  Result = Struct.new(
    :success,
    :cart,
    :merged_items,
    :rejected_items,
    :is_reused,
    :migration_id,
    :error,
    :status_code,
    keyword_init: true
  )

  def self.migrate_guest_cart(cart:, items:, migration_id:)
    new(cart: cart, items: items, migration_id: migration_id).call
  end

  def initialize(cart:, items:, migration_id:)
    @cart = cart
    @items = Array(items)
    @migration_id = migration_id.to_s.strip.presence
  end

  def call
    return Result.new(success: false, error: "Cart is required", status_code: :unprocessable_entity) unless @cart
    return Result.new(success: false, error: "Migration ID is required", status_code: :unprocessable_entity) if @migration_id.blank?

    # 1. Fast-path idempotency check before lock
    existing = CartMigration.find_by(migration_id: @migration_id)
    if existing
      if existing.user_id != @cart.user_id || existing.cart_id != @cart.id || existing.org_id != @cart.org_id
        return Result.new(
          success: false,
          error: "Migration ID mismatch",
          status_code: :forbidden
        )
      end

      if existing.completed?
        return Result.new(
          success: true,
          cart: @cart.reload,
          merged_items: existing.merged_items,
          rejected_items: existing.rejected_items,
          is_reused: true,
          migration_id: @migration_id,
          status_code: :ok
        )
      end
    end

    # 2. Transactional execution under Cart row lock
    begin
      @cart.with_lock do
        # Re-check under lock in case of concurrent worker race
        existing_under_lock = CartMigration.find_by(migration_id: @migration_id)
        if existing_under_lock
          if existing_under_lock.user_id != @cart.user_id || existing_under_lock.cart_id != @cart.id || existing_under_lock.org_id != @cart.org_id
            return Result.new(
              success: false,
              error: "Migration ID mismatch",
              status_code: :forbidden
            )
          end

          if existing_under_lock.completed?
            return Result.new(
              success: true,
              cart: @cart.reload,
              merged_items: existing_under_lock.merged_items,
              rejected_items: existing_under_lock.rejected_items,
              is_reused: true,
              migration_id: @migration_id,
              status_code: :ok
            )
          end
        end

        if @items.empty?
          CartMigration.create!(
            cart: @cart,
            user: @cart.user,
            org_id: @cart.org_id,
            migration_id: @migration_id,
            status: "completed",
            source_items: [],
            merged_items: [],
            rejected_items: []
          )
          return Result.new(
            success: true,
            cart: @cart.reload,
            merged_items: [],
            rejected_items: [],
            is_reused: false,
            migration_id: @migration_id,
            status_code: :ok
          )
        end

        # Deduplicate and aggregate quantities by [product_id, variant_id]
        aggregated_items = {}
        invalid_format_items = []

        @items.each do |raw_item|
          item = raw_item.respond_to?(:with_indifferent_access) ? raw_item.with_indifferent_access : raw_item
          product_id = item[:product_id] || item["product_id"]
          variant_id = item[:product_variant_id] || item["product_variant_id"]
          qty = (item[:quantity] || item["quantity"]).to_i

          if product_id.blank? || variant_id.blank? || qty <= 0
            invalid_format_items << {
              product_id: product_id,
              product_variant_id: variant_id,
              requested_quantity: qty,
              unfulfilled_quantity: [qty, 0].max,
              reason: qty <= 0 ? "Quantity must be greater than zero" : "Invalid product or variant specification",
            }
            next
          end

          key = [product_id.to_i, variant_id.to_i]
          aggregated_items[key] ||= {
            product_id: product_id.to_i,
            product_variant_id: variant_id.to_i,
            quantity: 0,
          }
          aggregated_items[key][:quantity] += qty
        end

        # Deterministic lock order: sort by product_variant_id ASC to prevent deadlocks
        sorted_items = aggregated_items.values.sort_by { |i| i[:product_variant_id] }

        merged_items = []
        rejected_items = invalid_format_items.dup

        sorted_items.each do |item|
          product_id = item[:product_id]
          variant_id = item[:product_variant_id]
          requested_qty = item[:quantity]

          product = Product.where(org_id: @cart.org_id).find_by(id: product_id)
          if product.nil?
            rejected_items << {
              product_id: product_id,
              product_name: nil,
              product_variant_id: variant_id,
              variant_name: nil,
              requested_quantity: requested_qty,
              unfulfilled_quantity: requested_qty,
              reason: "Product not found or unavailable in this store",
            }
            next
          end

          # Only what the shop can sell today, as when an item is added to the cart by hand.
          if product.status != "active"
            rejected_items << {
              product_id: product.id,
              product_name: product.name,
              product_variant_id: variant_id,
              variant_name: nil,
              requested_quantity: requested_qty,
              unfulfilled_quantity: requested_qty,
              reason: "Product is not available for purchase",
            }
            next
          end

          variant = product.variants.find_by(id: variant_id)
          if variant.nil?
            rejected_items << {
              product_id: product.id,
              product_name: product.name,
              product_variant_id: variant_id,
              variant_name: nil,
              requested_quantity: requested_qty,
              unfulfilled_quantity: requested_qty,
              reason: "Product variant not found",
            }
            next
          end

          unless variant.is_active?
            rejected_items << {
              product_id: product.id,
              product_name: product.name,
              product_variant_id: variant.id,
              variant_name: variant.name,
              requested_quantity: requested_qty,
              unfulfilled_quantity: requested_qty,
              reason: "Variant is not available for purchase",
            }
            next
          end

          # Deterministic pessimistic lock on variant to ensure atomic stock validation
          variant.lock!

          if variant.stock <= 0
            rejected_items << {
              product_id: product.id,
              product_name: product.name,
              product_variant_id: variant.id,
              variant_name: variant.name,
              requested_quantity: requested_qty,
              unfulfilled_quantity: requested_qty,
              reason: "Out of stock",
            }
            next
          end

          cart_item = @cart.cart_items.find_or_initialize_by(
            product_id: product.id,
            product_variant_id: variant.id
          )
          cart_item.product = product
          cart_item.product_variant = variant

          existing_qty = cart_item.persisted? ? cart_item.quantity : 0
          target_qty = existing_qty + requested_qty

          if existing_qty >= variant.stock
            rejected_items << {
              product_id: product.id,
              product_name: product.name,
              product_variant_id: variant.id,
              variant_name: variant.name,
              requested_quantity: requested_qty,
              unfulfilled_quantity: requested_qty,
              current_quantity_in_cart: existing_qty,
              reason: "Maximum available stock (#{variant.stock}) already in cart",
            }
          elsif target_qty > variant.stock
            added_qty = variant.stock - existing_qty
            unfulfilled_qty = requested_qty - added_qty
            cart_item.quantity = variant.stock
            cart_item.save!

            merged_items << {
              product_id: product.id,
              product_name: product.name,
              product_variant_id: variant.id,
              variant_name: variant.name,
              quantity_added: added_qty,
              total_quantity: variant.stock,
              adjusted: true,
              original_requested: requested_qty,
            }
            rejected_items << {
              product_id: product.id,
              product_name: product.name,
              product_variant_id: variant.id,
              variant_name: variant.name,
              requested_quantity: requested_qty,
              unfulfilled_quantity: unfulfilled_qty,
              reason: "Quantity adjusted to maximum available stock (#{variant.stock})",
            }
          else
            cart_item.quantity = target_qty
            cart_item.save!

            merged_items << {
              product_id: product.id,
              product_name: product.name,
              product_variant_id: variant.id,
              variant_name: variant.name,
              quantity_added: requested_qty,
              total_quantity: target_qty,
              adjusted: false,
            }
          end
        end

        migration_status = rejected_items.empty? ? "completed" : "partial"

        CartMigration.create!(
          cart: @cart,
          user: @cart.user,
          org_id: @cart.org_id,
          migration_id: @migration_id,
          status: migration_status,
          source_items: @items,
          merged_items: merged_items,
          rejected_items: rejected_items
        )

        Result.new(
          success: true,
          cart: @cart.reload,
          merged_items: merged_items,
          rejected_items: rejected_items,
          is_reused: false,
          migration_id: @migration_id,
          status_code: :ok
        )
      end
    rescue ActiveRecord::RecordNotUnique
      # Concurrency race: another worker won the migration insertion
      winner = CartMigration.find_by(migration_id: @migration_id)
      if winner
        if winner.user_id != @cart.user_id || winner.cart_id != @cart.id || winner.org_id != @cart.org_id
          return Result.new(
            success: false,
            error: "Migration ID mismatch",
            status_code: :forbidden
          )
        end

        Result.new(
          success: winner.completed?,
          cart: @cart.reload,
          merged_items: winner.merged_items,
          rejected_items: winner.rejected_items,
          is_reused: true,
          migration_id: @migration_id,
          status_code: :ok
        )
      else
        Result.new(
          success: false,
          error: "Concurrent migration conflict",
          status_code: :conflict
        )
      end
    end
  end
end
