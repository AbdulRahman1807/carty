# app/controllers/api/v1/reviews_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class ReviewsController < ApplicationController
      include Paginatable
      include Authorization

      allow_unauthenticated_access only: [:index, :eligibility]
      # Why a customer can't review (ReviewEligibilityService) and the status code that goes with it.
      ELIGIBILITY_STATUS = Hash.new(:forbidden).merge(not_signed_in: :unauthorized, already_reviewed: :unprocessable_entity).freeze
      MODERATION_ACTIONS = { "approved" => "review.approved", "rejected" => "review.rejected", "pending" => "review.reopened" }.freeze
      # Reports are the shoppers' opinion, so one wrong click on the form is bounded: one per review.
      REPORT_PARAMS = %i[reason note].freeze

      # Public list orders: newest (default), best rated first, worst rated first.
      REVIEW_SORTS = { "newest" => :recent, "highest" => :highest_rated, "lowest" => :lowest_rated }.freeze

      before_action :refuse_draft_store, only: :index, if: -> { params[:product_id].present? }
      before_action :set_product, if: -> { params[:product_id].present? }

      # GET /api/v1/products/:product_id/reviews (Public approved list + aggregates)
      # GET /api/v1/reviews (Admin moderation list)
      def index
        if @product
          # Public endpoint: strictly approved reviews only
          reviews = @product.reviews.approved.includes(:user, :order, :organization)
          reviews = reviews.where(rating: min_rating..) if min_rating
          reviews = reviews.public_send(REVIEW_SORTS.fetch(params[:sort].to_s, :recent))
          reviews = paginate(reviews)

          aggregates = ProductRatingService.aggregates_for(@product)

          render_success(
            {
              data: ReviewBlueprint.render_as_json(reviews),
              meta: {
                current_page: reviews.current_page,
                per_page: reviews.per_page,
                total_pages: reviews.total_pages,
                total_count: reviews.total_entries,
                rating_aggregates: aggregates,
              },
            }
          )
        else
          # Admin-only endpoint: all reviews in store filtered by status
          unless current_user&.store_team?
            return render_error("common.forbidden", "Store team access required", :forbidden)
          end

          store_reviews = Review.where(org_id: current_user.org_id)
          scope = store_reviews.includes(:product, :user, :order, :reports, :organization).recent
          scope = scope.where(status: params[:status]) if params[:status].present?
          scope = scope.reported if params[:reported] == "true"

          reviews = paginate(scope)

          render_success(
            {
              data: ReviewBlueprint.render_as_json(reviews, view: :admin),
              meta: {
                current_page: reviews.current_page,
                per_page: reviews.per_page,
                total_pages: reviews.total_pages,
                total_count: reviews.total_entries,
                # What each tab holds, and how many wait for the team.
                status_counts: Review::STATUSES.index_with { |status| store_reviews.where(status: status).count },
                reported_count: store_reviews.reported.count,
              },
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

      # GET /api/v1/products/:product_id/reviews/eligibility
      # What the review form needs: whether this shopper can review the product (and if not,
      # why), and their own review if they've written one. Public, so a signed-out shopper
      # is told to sign in.
      def eligibility
        result = ReviewEligibilityService.check(user: current_user, product: @product)
        own = current_user && !current_user.guest? ? @product.reviews.find_by(user_id: current_user.id) : nil

        render_success(
          {
            can_review: result.allowed?,
            reason: result.reason,
            message: result.reason && ReviewEligibilityService::MESSAGES.fetch(result.reason),
            review: own && ReviewBlueprint.render_as_json(own),
          }
        )
      end

      # POST /api/v1/products/:product_id/reviews
      # Only a customer who has received the product, once each; it waits for the team.
      def create
        result = ReviewEligibilityService.check(user: current_user, product: @product)
        unless result.allowed?
          return render_error("reviews.already_reviewed", ReviewEligibilityService::MESSAGES.fetch(result.reason),
                              ELIGIBILITY_STATUS[result.reason])
        end

        @review = @product.reviews.build(review_params)
        @review.user = current_user
        @review.order = ReviewEligibilityService.delivered_order_for(user: current_user, product: @product)
        @review.org_id = @product.org_id
        @review.is_verified_purchase = true # received it, as checked above; new reviews wait for moderation

        if @review.save
          render_success(
            ReviewBlueprint.render_as_json(@review),
            "reviews.created",
            nil,
            :created
          )
        else
          render_record(@review)
        end
      rescue ActiveRecord::RecordNotUnique
        # Another request (a double click, a second tab) saved this customer's review between the
        # checks above and this one's insert; the unique index refused the second.
        render_error("reviews.already_reviewed", ReviewEligibilityService::MESSAGES.fetch(:already_reviewed), :unprocessable_entity)
      end

      # PATCH /api/v1/products/:product_id/reviews/:id
      def update
        @review = find_review
        return render_error("common.not_found", "Review not found", :not_found) unless @review

        unless can_modify?(@review)
          return render_error("common.forbidden", "Not authorized to modify this review", :forbidden)
        end

        # An edit sends the review back for moderation, and says it was edited once published.
        @review.revise(review_params)

        if @review.save
          render_success(ReviewBlueprint.render_as_json(@review), "reviews.updated")
        else
          render_record(@review)
        end
      end

      # DELETE /api/v1/products/:product_id/reviews/:id
      def destroy
        @review = find_review
        return render_error("common.not_found", "Review not found", :not_found) unless @review

        unless can_modify?(@review)
          return render_error("common.forbidden", "Only the author can delete a review. The team rejects a review instead.", :forbidden)
        end

        @review.destroy
        render_success(nil, "reviews.deleted")
      end

      # PATCH /api/v1/reviews/:id/moderate (Admin-only)
      def moderate
        unless current_user&.store_team?
          return render_error("common.forbidden", "Only the store team can moderate reviews", :forbidden)
        end

        review = Review.find_by(id: params[:id], org_id: current_user.org_id)
        return render_error("common.not_found", "Review not found", :not_found) unless review

        new_status = params[:status].to_s.strip
        unless Review::STATUSES.include?(new_status)
          return render_error("reviews.invalid_status", "Status must be pending, approved, or rejected", :unprocessable_entity)
        end

        saved = Review.transaction do
          raise ActiveRecord::Rollback unless review.moderate!(new_status, current_user, params[:moderation_note], reason: params[:rejection_reason].to_s.strip)

          ActivityEvent.record!(action: MODERATION_ACTIONS.fetch(new_status), actor: current_user, subject: review, store: current_user.organization,
                                metadata: { rating: review.rating, rejection_reason: review.rejection_reason }.compact)
          true
        end

        if saved
          render_success(ReviewBlueprint.render_as_json(review, view: :admin), "reviews.moderated")
        else
          render_record(review)
        end
      end

      # POST /api/v1/products/:product_id/reviews/:id/report
      # A signed-in shopper tells the team a published review breaks the rules. Reporting changes
      # nothing for the shopper who reads it: the team decides.
      def report
        review = @product.reviews.approved.find_by(id: params[:id])
        return render_error("common.not_found", "Review not found", :not_found) unless review

        if review.user_id == current_user.id
          return render_error("reviews.report_own", "You can't report your own review", :unprocessable_entity)
        end

        input = params.fetch(:report, {}).permit(*REPORT_PARAMS)
        report = review.reports.find_or_initialize_by(user: current_user)
        report.assign_attributes(input) if report.new_record?
        if report.save
          render_success({ reported: true }, "reviews.reported", nil, :created)
        else
          render_record(report)
        end
      end

      # PATCH /api/v1/reviews/:id/reply (store team): the store's public answer; a blank one removes it.
      def reply
        unless current_user&.store_team?
          return render_error("common.forbidden", "Only the store team can reply to reviews", :forbidden)
        end

        review = Review.find_by(id: params[:id], org_id: current_user.org_id)
        return render_error("common.not_found", "Review not found", :not_found) unless review

        saved = Review.transaction do
          raise ActiveRecord::Rollback unless review.reply!(params[:reply_body], current_user)

          ActivityEvent.record!(action: review.reply_body ? "review.replied" : "review.reply_removed", actor: current_user,
                                subject: review, store: current_user.organization)
          true
        end

        if saved
          render_success(ReviewBlueprint.render_as_json(review, view: :admin), "reviews.replied")
        else
          render_record(review)
        end
      end

      private

      # "4 stars and up": only a whole rating from 1 to 5 filters.
      def min_rating
        value = params[:min_rating].to_i
        value if value.between?(1, 5)
      end

      def set_product
        @product = Product.find_by(id: params[:product_id])
        @product = nil unless @product&.status == "active" || current_user&.store_team?
        return render_error("common.not_found", "Product not found", :not_found) unless @product

        target_org = Current.store || current_user&.organization
        if target_org && @product.org_id != target_org.id
          render_error("common.forbidden", "Cross-store review creation not allowed", :forbidden)
        end
      end

      def find_review
        if @product
          @product.reviews.find_by(id: params[:id])
        else
          Review.find_by(id: params[:id])
        end
      end

      # Only the author edits or deletes a review. The team never changes a review's text: it
      # approves or rejects it (IS 19000:2022).
      def can_modify?(review)
        current_user.present? && review.user_id == current_user.id
      end

      def review_params
        if params[:review].present?
          params.expect(review: [:rating, :title, :body])
        else
          ActionController::Parameters.new
        end
      end
    end
  end
end
