# frozen_string_literal: true

module Api
  module V1
    module Admin
      # Discount codes (Admin › Coupons). Owner-only: a code gives money away, like a refund.
      # Customers apply a code at checkout (PricingService, CouponValidator); it must be signed
      # in, as each code is limited per customer.
      class CouponsController < ApplicationController
        include ResponseRenderingConcern

        AUDITED = %w[code description discount_type discount_value min_subtotal max_discount starts_at expires_at
                     max_redemptions max_redemptions_per_user is_active category_id].freeze

        before_action :require_owner!
        before_action :set_coupon, only: [:update, :destroy]

        # GET /api/v1/admin/coupons
        def index
          coupons = Coupon.where(org_id: current_store.id).includes(:category).order(created_at: :desc, id: :desc).to_a
          uses = CouponRedemption.active.where(coupon_id: coupons.map(&:id)).group(:coupon_id).count
          render_success(coupons.map { |coupon| coupon_payload(coupon, uses.fetch(coupon.id, 0)) })
        end

        # POST /api/v1/admin/coupons
        def create
          save_coupon(Coupon.new(coupon_params.merge(org_id: current_store.id)), action: "coupon.created", status: :created)
        end

        # PATCH /api/v1/admin/coupons/:id
        def update
          @coupon.assign_attributes(coupon_params)
          save_coupon(@coupon, action: "coupon.updated", status: :ok)
        end

        # DELETE /api/v1/admin/coupons/:id
        # Only a code no order has used; a used one is switched off instead, so its orders and
        # limits keep their history.
        def destroy
          if @coupon.coupon_redemptions.exists? || @coupon.orders.exists?
            return render_error("common.operation_failed", "This code has been used on orders. Switch it off instead.", :unprocessable_content)
          end

          Coupon.transaction do
            ActivityEvent.record!(action: "coupon.deleted", actor: current_user, subject: @coupon, store: current_store,
                                  metadata: { code: @coupon.code })
            @coupon.destroy!
          end
          render_success(nil, "common.deleted", "Coupon deleted")
        end

        private

        def set_coupon
          @coupon = Coupon.where(org_id: current_store.id).find_by(id: params[:id])
          render_error("common.not_found", "Coupon not found", :not_found) unless @coupon
        end

        def coupon_params
          params.expect(coupon: [:code, :description, :discount_type, :discount_value, :min_subtotal, :max_discount,
                                 :starts_at, :expires_at, :max_redemptions, :max_redemptions_per_user, :is_active, :category_id,])
        end

        def save_coupon(coupon, action:, status:)
          before = coupon.new_record? ? {} : AUDITED.index_with { |attribute| coupon.attribute_in_database(attribute) }
          saved = Coupon.transaction do
            raise ActiveRecord::Rollback unless coupon.save

            changes = ActivityEvent.diff(before, AUDITED.index_with { |attribute| coupon.public_send(attribute) })
            unless action == "coupon.updated" && changes.empty?
              ActivityEvent.record!(action: action, actor: current_user, subject: coupon, store: current_store, changes: changes)
            end
            true
          end

          if saved
            uses = coupon.active_redemptions_count
            render_success(coupon_payload(coupon.reload, uses), status == :created ? "common.created" : "common.updated", nil, status)
          else
            handle_response(coupon)
          end
        end

        # Amounts are decimal strings, as everywhere in the API.
        def coupon_payload(coupon, uses)
          {
            id: coupon.id,
            code: coupon.code,
            description: coupon.description,
            discount_type: coupon.discount_type,
            discount_value: Inr.decimal(coupon.discount_value),
            min_subtotal: Inr.decimal(coupon.min_subtotal),
            max_discount: coupon.max_discount && Inr.decimal(coupon.max_discount),
            starts_at: coupon.starts_at,
            expires_at: coupon.expires_at,
            max_redemptions: coupon.max_redemptions,
            max_redemptions_per_user: coupon.max_redemptions_per_user,
            is_active: coupon.is_active,
            category: coupon.category && { id: coupon.category.id, name: coupon.category.name },
            uses: uses,
            state: state(coupon, uses),
            created_at: coupon.created_at,
          }
        end

        # What a shopper would find if they tried the code now.
        def state(coupon, uses, now = Time.current)
          return "off" unless coupon.is_active
          return "scheduled" if coupon.starts_at.present? && now < coupon.starts_at
          return "expired" if coupon.expires_at.present? && now > coupon.expires_at
          return "used_up" if coupon.max_redemptions.present? && uses >= coupon.max_redemptions

          "active"
        end
      end
    end
  end
end
