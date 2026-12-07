# frozen_string_literal: true

module Api
  module V1
    # The signed-in customer's saved products. Adding and removing are idempotent, so a repeated
    # tap or a retried request leaves the list as asked.
    class WishlistController < ApplicationController
      include ResponseRenderingConcern

      # GET /api/v1/wishlist: the products on sale, the most recently saved first.
      def index
        products = Product
          .where(org_id: current_store&.id, status: "active")
          .joins(:wishlist_items).merge(current_user.wishlist_items)
          .includes(:category, :variants, :product_attributes, images_attachments: :blob)
          .order("wishlist_items.created_at DESC, wishlist_items.id DESC")

        render_success(ProductBlueprint.render_as_json(products), nil, "Wishlist retrieved successfully")
      end

      # PUT /api/v1/wishlist/:product_id
      def add
        product = Product.find_by(id: params[:product_id], org_id: current_store&.id, status: "active")
        return render_error("common.not_found", "Product not found", :not_found) unless product

        begin
          current_user.wishlist_items.find_or_create_by!(product: product)
        rescue ActiveRecord::RecordNotUnique
          nil # saved by a parallel request: the product is on the list either way
        end

        render_success({ product_id: product.id }, nil, "Added to wishlist")
      end

      # DELETE /api/v1/wishlist/:product_id
      def remove
        current_user.wishlist_items.where(product_id: params[:product_id]).delete_all
        render_success({ product_id: params[:product_id].to_i }, nil, "Removed from wishlist")
      end
    end
  end
end
