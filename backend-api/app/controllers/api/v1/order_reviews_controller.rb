# frozen_string_literal: true

module Api
  module V1
    # Reviewing what an order delivered, from the link in the review request email (the order's
    # signed :review_request token). It needs no sign-in, so guests can review too: a guest's review
    # belongs to the order, an account's to the account.
    #
    # The token only allows reviewing this order's products and reading, editing or withdrawing
    # those reviews. It doesn't open the order. The rules are ReviewEligibilityService.check_order's.
    class OrderReviewsController < ApplicationController
      include ResponseRenderingConcern

      allow_unauthenticated_access
      before_action :set_order

      INVALID_LINK = "This review link isn't valid, or it has expired. If you have an account, you can review from the product page after signing in."

      REASON_STATUS = Hash.new(:forbidden).merge(already_reviewed: :unprocessable_entity).freeze

      # GET /api/v1/order_reviews/:token
      # What the review page shows: the order's products, with each one's review (if written) and
      # whether it can still be reviewed.
      def show
        render_success(
          {
            order_number: @order.order_number,
            store_name: @order.organization&.name,
            delivered_at: @order.delivered_at,
            items: products.map { |product| item_payload(product) },
          }
        )
      end

      # POST /api/v1/order_reviews/:token/reviews  { product_id, review: { rating, title, body } }
      def create
        product = products.find { |candidate| candidate.id == params[:product_id].to_i }
        return render_error("common.not_found", "That product isn't in this order.", :not_found) unless product

        result = ReviewEligibilityService.check_order(order: @order, product: product)
        unless result.allowed?
          return render_error("reviews.already_reviewed", ReviewEligibilityService::MESSAGES.fetch(result.reason), REASON_STATUS[result.reason])
        end

        review = product.reviews.build(review_params)
        review.order = @order
        review.user = @order.user unless @order.user.guest?
        review.org_id = product.org_id
        review.is_verified_purchase = true # delivered, as checked above; it waits for moderation
        if review.save
          render_success(ReviewBlueprint.render_as_json(review), "reviews.created", nil, :created)
        else
          handle_response(review)
        end
      rescue ActiveRecord::RecordNotUnique
        render_error("reviews.already_reviewed", ReviewEligibilityService::MESSAGES.fetch(:already_reviewed), :unprocessable_entity)
      end

      # PATCH /api/v1/order_reviews/:token/reviews/:id
      def update
        review = find_review
        return render_error("common.not_found", "Review not found", :not_found) unless review

        review.revise(review_params)
        if review.save
          render_success(ReviewBlueprint.render_as_json(review), "reviews.updated")
        else
          handle_response(review)
        end
      end

      # DELETE /api/v1/order_reviews/:token/reviews/:id
      def destroy
        review = find_review
        return render_error("common.not_found", "Review not found", :not_found) unless review

        review.destroy
        render_success(nil, "reviews.deleted")
      end

      private

      def set_order
        store = Current.store || Organization.current_store
        @order = Order.find_by_token_for(:review_request, params[:token].to_s)
        return if @order && store && @order.org_id == store.id

        render_error("common.not_found", INVALID_LINK, :not_found)
      end

      # The order's distinct products, in the order they were bought.
      def products
        @products ||= @order.order_items.includes(:product).filter_map(&:product).uniq
      end

      # This order's reviews: the guest's own, or an account's review of one of its products.
      def find_review
        scope = @order.user.guest? ? @order.reviews : Review.where(user_id: @order.user_id, product_id: products.map(&:id))
        scope.find_by(id: params[:id])
      end

      def own_review(product)
        @order.user.guest? ? @order.reviews.find_by(product_id: product.id) : product.reviews.find_by(user_id: @order.user_id)
      end

      def item_payload(product)
        review = own_review(product)
        result = ReviewEligibilityService.check_order(order: @order, product: product)
        {
          product_id: product.id,
          name: product.name,
          slug: product.slug,
          image: ProductBlueprint.render_as_hash(product)[:images]&.first,
          can_review: result.allowed?,
          reason: result.reason,
          message: result.reason && ReviewEligibilityService::MESSAGES.fetch(result.reason),
          review: review && ReviewBlueprint.render_as_hash(review),
        }
      end

      def review_params
        params[:review].present? ? params.expect(review: [:rating, :title, :body]) : ActionController::Parameters.new
      end
    end
  end
end
