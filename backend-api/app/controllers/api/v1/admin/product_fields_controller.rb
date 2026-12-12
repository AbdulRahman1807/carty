# frozen_string_literal: true

module Api
  module V1
    module Admin
      # The store's product fields (Admin › Product fields), managed by the store team.
      class ProductFieldsController < ApplicationController
        AUDITED = %w[label kind choices unit filterable all_products].freeze

        before_action :require_store_team!
        before_action :set_field, only: [:update, :destroy]

        # GET /api/v1/admin/product_fields
        def index
          render_success(payload(fields.ordered.includes(:category_product_fields)))
        end

        # GET /api/v1/admin/product_fields/applicable?category_id=
        # The fields a product in that category has, in the order shown; with no category, those
        # for all products.
        def applicable
          category = Category.where(org_id: current_store.id).find_by(id: params[:category_id]) if params[:category_id].present?
          return render_error("common.not_found", "Category not found", :not_found) if params[:category_id].present? && !category

          render_success(ProductFieldBlueprint.render_as_hash(ProductField.applicable_to(current_store.id, category)))
        end

        # GET /api/v1/admin/product_fields/other_specs: the names of ordinary specifications.
        def other_specs
          render_success(ProductFieldLinking.other_names(current_store.id))
        end

        # POST /api/v1/admin/product_fields/from_spec  { name, preview, product_field: { kind, ... } }
        # Makes the specifications of that name values of a field: a new one, or the one that
        # already has the name. With preview, only says what would happen.
        def from_spec
          ids = category_ids
          return render_foreign_category if foreign_category?(ids)

          linking = linking_for(params[:name].to_s.squish, ids)
          return render_error("common.not_found", "No product has that specification", :not_found) unless linking.any?

          previewing = ActiveModel::Type::Boolean.new.cast(params[:preview])
          done = previewing ? linking.preview : linking.apply! { record_linking(linking) }
          return render_refused(linking.field) if linking.field.errors.any? || !done

          render_success(linking.result)
        end

        # POST /api/v1/admin/product_fields  { product_field: { label, kind, ..., category_ids: [] } }
        def create
          save_field(fields.new(field_attributes), action: "product_field.created", status: :created)
        end

        # PATCH /api/v1/admin/product_fields/:id
        def update
          @field.assign_attributes(field_attributes)
          save_field(@field, action: "product_field.updated", status: :ok)
        end

        # DELETE /api/v1/admin/product_fields/:id: its values stay, as ordinary specifications.
        def destroy
          ProductField.transaction do
            ActivityEvent.record!(action: "product_field.deleted", actor: current_user, subject: @field, store: current_store,
                                  metadata: { name: @field.label, products: products_counts.fetch(@field.id, 0) })
            @field.destroy!
          end
          render_success(nil, "common.deleted", "Field deleted")
        end

        # PUT /api/v1/admin/product_fields/reorder  { ids: [...] }, every field once
        def reorder
          ids = Array(params[:ids]).map(&:to_i)
          unless ids.sort == fields.ids.sort
            return render_error("common.validation_error", "Send every field once, in the new order", :unprocessable_entity)
          end

          ProductField.transaction do
            # rubocop:disable Rails/SkipsModelValidations -- only positions change, in one statement
            fields.update_all(["position = array_position(ARRAY[?]::bigint[], id) - 1", ids]) if ids.any?
            # rubocop:enable Rails/SkipsModelValidations
            ActivityEvent.record!(action: "product_fields.reordered", actor: current_user, subject: current_store, store: current_store,
                                  metadata: { order: fields.ordered.pluck(:label) })
          end
          render_success(payload(fields.ordered.includes(:category_product_fields)))
        end

        private

        def fields
          ProductField.where(org_id: current_store.id)
        end

        def set_field
          @field = fields.find_by(id: params[:id])
          render_error("common.not_found", "Field not found", :not_found) unless @field
        end

        def field_params
          params.expect(product_field: [:label, :kind, :unit, :filterable, :all_products, :add_values_as_choices, { choices: [], category_ids: [] }])
        end

        def field_attributes
          field_params.except(:category_ids)
        end

        # The categories to assign, or nil to leave them as they are.
        def category_ids
          return unless field_params.key?(:category_ids)

          field_params[:category_ids].compact_blank.map(&:to_i).uniq
        end

        def save_field(product_field, action:, status:)
          ids = category_ids
          return render_foreign_category if foreign_category?(ids)

          before = audit_snapshot(product_field)
          saved = ProductField.transaction do
            raise ActiveRecord::Rollback unless product_field.save

            product_field.assign_categories!(ids) if ids
            record_activity(product_field, action, before)
            true
          end
          return render_refused(product_field) unless saved

          product_field.category_product_fields.reload
          render_success(ProductFieldBlueprint.render_as_hash(product_field, view: :admin, counts: products_counts),
                         status == :created ? "common.created" : "common.updated", nil, status)
        end

        def foreign_category?(ids)
          ids.present? && Category.where(org_id: current_store.id, id: ids).count != ids.size
        end

        def render_foreign_category
          render_error("common.validation_error", "Choose categories from your store", :unprocessable_entity)
        end

        # The field with that name keeps its own settings; a new one takes the ones sent.
        def linking_for(name, ids)
          add_choices = ActiveModel::Type::Boolean.new.cast(params.dig(:product_field, :add_values_as_choices))
          existing = fields.where("lower(label) = ?", name.downcase).first
          return ProductFieldLinking.new(existing, name, add_values_as_choices: add_choices) if existing

          label = ProductFieldLinking.other_names(current_store.id).find { |used| used[:name].casecmp?(name) }&.fetch(:name)
          made = fields.new(field_attributes.except(:label, :add_values_as_choices).merge(label: label || name))
          ProductFieldLinking.new(made, name, category_ids: ids)
        end

        def record_linking(linking)
          ActivityEvent.record!(action: "product_field.specifications_linked", actor: current_user, subject: linking.field,
                                store: current_store, metadata: { name: linking.field.label, products: linking.result[:linked_count] })
        end

        # A pick list refused for values it lacks says which, so the form can offer to add them.
        def render_refused(product_field)
          missing = product_field.values_missing_from_choices
          return render_record(product_field) if missing.empty?

          render_error("common.validation_error", product_field.errors.full_messages.join(", "), :unprocessable_entity,
                       data: { missing_choices: missing })
        end

        def record_activity(product_field, action, before)
          changes = ActivityEvent.diff(before, audit_snapshot(product_field))
          return if action == "product_field.updated" && changes.empty?

          ActivityEvent.record!(action: action, actor: current_user, subject: product_field, store: current_store, changes: changes)
        end

        # The audited values as saved (before unsaved changes), or as they are once saved.
        def audit_snapshot(product_field)
          return {} if product_field.new_record?

          AUDITED.index_with { |attribute| product_field.attribute_in_database(attribute) }
                 .merge("categories" => CategoryProductField.where(product_field_id: product_field.id).joins(:category).order("categories.name").pluck("categories.name"))
        end

        def products_counts
          ProductAttribute.where(product_field_id: fields.select(:id)).group(:product_field_id).distinct.count(:product_id)
        end

        def payload(list)
          ProductFieldBlueprint.render_as_hash(list.to_a, view: :admin, counts: products_counts)
        end
      end
    end
  end
end
