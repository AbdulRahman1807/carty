# frozen_string_literal: true

module Api
  module V1
    module Admin
      # GET /api/v1/admin/activity_events?category=settings|store|team|money|content&actor_id=
      # The store's activity log (ActivityEvent), newest first. Owners only.
      class ActivityEventsController < ApplicationController
        include Paginatable

        CATEGORIES = {
          "settings" => %w[settings.updated],
          "store" => %w[store.published store.unpublished],
          "team" => %w[team.invited team.invitation_resent team.invitation_accepted team.role_changed team.removed customer.deleted],
          "money" => %w[payment.refunded payment.refund_recorded refund.marked_failed payment_review.resolved order.created_for_customer
                        order.cancelled order.returned_to_origin return.completed coupon.created coupon.updated coupon.deleted],
          "content" => %w[collection.created collection.updated collection.deleted banner.created banner.updated banner.deleted
                          announcement.created announcement.updated announcement.deleted homepage.updated store_content.updated
                          products.imported categories.reordered category.fields_reordered product_field.created
                          product_field.updated product_field.deleted product_field.specifications_linked product_fields.reordered
                          review.approved review.rejected review.reopened review.replied review.reply_removed],
        }.freeze

        before_action :require_owner!

        def index
          scope = ActivityEvent.where(org_id: current_store.id).recent_first
          scope = scope.where(action: CATEGORIES.fetch(params[:category])) if CATEGORIES.key?(params[:category])
          scope = scope.where(actor_id: params[:actor_id]) if params[:actor_id].present?

          events = paginate(scope)
          render_success(
            {
              data: events.map { |event| event_json(event) },
              meta: pagination_meta(events),
            }
          )
        end

        private

        def event_json(event)
          {
            id: event.id,
            action: event.action,
            description: event.description,
            actor: {
              id: event.actor_id,
              name: event.actor_name,
              email: event.actor_email,
              role: event.actor_role,
            },
            subject: event.subject_type && { type: event.subject_type, id: event.subject_id, label: event.subject_label },
            changes: event.changes_made,
            metadata: event.metadata,
            ip_address: event.ip_address,
            created_at: event.created_at,
          }
        end
      end
    end
  end
end
