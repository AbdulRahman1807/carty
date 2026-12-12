# frozen_string_literal: true

module Api
  module V1
    module Admin
      # The fields one category offers, for the category editor: its own, which it orders, and the
      # ones it gets from all-product fields and the categories above it.
      class CategoryProductFieldsController < ApplicationController
        before_action :require_store_team!
        before_action :set_category

        # GET /api/v1/admin/categories/:category_id/product_fields
        def show
          render_success(payload)
        end

        # PUT /api/v1/admin/categories/:category_id/product_fields  { ids: [field ids] }
        # Every field assigned to the category once, in the new order.
        def update
          rows = @category.category_product_fields.to_a
          ids = Array(params[:ids]).map(&:to_i)
          unless ids.sort == rows.map(&:product_field_id).sort
            return render_error("common.validation_error", "Send every field of this category once, in the new order", :unprocessable_entity)
          end

          CategoryProductField.transaction do
            rows.each { |row| row.update!(position: ids.index(row.product_field_id)) }
            ActivityEvent.record!(action: "category.fields_reordered", actor: current_user, subject: @category, store: current_store,
                                  metadata: { order: assigned.map(&:label) })
          end
          render_success(payload)
        end

        private

        def set_category
          @category = Category.where(org_id: current_store.id).find_by(id: params[:category_id])
          render_error("common.not_found", "Category not found", :not_found) unless @category
        end

        def assigned
          @category.category_product_fields.reload.includes(:product_field).map(&:product_field)
        end

        # A field both assigned here and inherited is listed as assigned, so it can be ordered.
        def payload
          own = assigned
          inherited = ProductField.applicable_to(current_store.id, @category.parent) - own
          { assigned: ProductFieldBlueprint.render_as_hash(own), inherited: ProductFieldBlueprint.render_as_hash(inherited) }
        end
      end
    end
  end
end
