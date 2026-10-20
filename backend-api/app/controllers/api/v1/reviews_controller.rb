# app/controllers/api/v1/reviews_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class ReviewsController < ApplicationController
      include Authorization
      include ResponseRenderingConcern

      allow_unauthenticated_access only: [:index]
      before_action :set_product, if: -> { params[:product_id].present? }

      # GET /api/v1/products/:product_id/reviews (Public approved list + aggregates)
      # GET /api/v1/reviews (Admin moderation list)
      def index
        if @product
          # Public endpoint: strictly approved reviews only
          reviews = @product.reviews
                            .approved
                            .recent
                            .paginate(page: params[:page] || 1, per_page: params[:per_page] || 10)

          aggregates = ProductRatingService.aggregates_for(@product)

          render_success(
            {
              data: ReviewBlueprint.render_as_json(reviews),
              meta: {
                current_page: reviews.current_page,
                per_page: reviews.per_page,
                total_pages: reviews.total_pages,
                total_count: reviews.total_entries,
                rating_aggregates: aggregates
              }
            }
          )
        else
          # Admin-only endpoint: all reviews in store filtered by status
          unless current_user&.admin?
            return render_error("common.forbidden", "Admin access required", :forbidden)
          end

          scope = Review.where(org_id: current_user.org_id).recent
          scope = scope.where(status: params[:status]) if params[:status].present?

          reviews = scope.paginate(page: params[:page] || 1, per_page: params[:per_page] || 10)

          render_success(
            {
              data: ReviewBlueprint.render_as_json(reviews, view: :admin),
              meta: {
                current_page: reviews.current_page,
                per_page: reviews.per_page,
                total_pages: reviews.total_pages,
                total_count: reviews.total_entries
              }
            }
          )
        end
      end

      # GET /api/v1/products/:product_id/reviews/my_review
      def my_review
        unless current_user
          return render_error("common.unauthorized", "Authentication required", :unauthorized)
        end

        review = @product.reviews.find_by(user_id: current_user.id)
        if review
          render_success(ReviewBlueprint.render_as_json(review))
        else
          render_error("common.not_found", "No review found for this product", :not_found)
        end
      end

      # POST /api/v1/products/:product_id/reviews
      def create
        unless current_user
          return render_error("common.unauthorized", "Authentication required to review", :unauthorized)
        end

        if current_user.respond_to?(:guest?) && current_user.guest?
          return render_error("common.forbidden", "Guest checkout accounts cannot submit reviews", :forbidden)
        end

        # Store scope check: product must belong to user's organization
        unless current_user.admin? || current_user.org_id == @product.org_id
          return render_error("common.forbidden", "Cross-store review creation not allowed", :forbidden)
        end

        # Duplicate review check
        if @product.reviews.where(user_id: current_user.id).exists?
          return render_error("reviews.already_reviewed", "You have already reviewed this product", :unprocessable_entity)
        end

        # Authoritatively derive verified purchase status from completed orders
        is_verified = ReviewEligibilityService.verified_purchase?(user: current_user, product: @product)

        @review = @product.reviews.build(review_params)
        @review.user = current_user
        @review.org_id = @product.org_id
        @review.is_verified_purchase = is_verified
        @review.status = "pending"

        if @review.save
          render_success(
            ReviewBlueprint.render_as_json(@review),
            "reviews.created",
            nil,
            :created
          )
        else
          handle_response(@review)
        end
      end

      # PATCH /api/v1/products/:product_id/reviews/:id
      def update
        @review = find_review
        return render_error("common.not_found", "Review not found", :not_found) unless @review

        unless can_modify?(@review)
          return render_error("common.forbidden", "Not authorized to modify this review", :forbidden)
        end

        # Edits by customer reset status to pending moderation
        new_attributes = review_params
        new_attributes = new_attributes.merge(status: "pending") unless current_user.admin?

        if @review.update(new_attributes)
          render_success(ReviewBlueprint.render_as_json(@review), "reviews.updated")
        else
          handle_response(@review)
        end
      end

      # DELETE /api/v1/products/:product_id/reviews/:id
      def destroy
        @review = find_review
        return render_error("common.not_found", "Review not found", :not_found) unless @review

        unless can_modify?(@review)
          return render_error("common.forbidden", "Not authorized to delete this review", :forbidden)
        end

        @review.destroy
        render_success(nil, "reviews.deleted")
      end

      # PATCH /api/v1/reviews/:id/moderate (Admin-only)
      def moderate
        unless current_user&.admin?
          return render_error("common.forbidden", "Only administrators can moderate reviews", :forbidden)
        end

        review = Review.find_by(id: params[:id], org_id: current_user.org_id)
        return render_error("common.not_found", "Review not found", :not_found) unless review

        new_status = params[:status].to_s.strip
        unless Review::STATUSES.include?(new_status)
          return render_error("reviews.invalid_status", "Status must be pending, approved, or rejected", :unprocessable_entity)
        end

        if review.moderate!(new_status, current_user, params[:moderation_note])
          render_success(
            ReviewBlueprint.render_as_json(review, view: :admin),
            "reviews.moderated"
          )
        else
          handle_response(review)
        end
      end

      private

      def set_product
        @product = Product.find_by(id: params[:product_id])
        return render_error("common.not_found", "Product not found", :not_found) unless @product

        target_org = Current.store || current_user&.organization
        if target_org && @product.org_id != target_org.id
          return render_error("common.forbidden", "Cross-store review creation not allowed", :forbidden)
        end
      end

      def find_review
        if @product
          @product.reviews.find_by(id: params[:id])
        else
          Review.find_by(id: params[:id])
        end
      end

      def can_modify?(review)
        return false unless current_user
        return true if current_user.admin? && review.org_id == current_user.org_id

        review.user_id == current_user.id
      end

      def review_params
        if params[:review].present?
          params.require(:review).permit(:rating, :title, :body)
        else
          ActionController::Parameters.new
        end
      end
    end
  end
end
