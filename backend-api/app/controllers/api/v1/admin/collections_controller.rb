# frozen_string_literal: true

module Api
  module V1
    module Admin
      # Collections, managed by the store team (Admin › Collections). A manual collection's
      # products are sent as an ordered product_ids list; an automatic one's as rules.
      class CollectionsController < ApplicationController
        include ResponseRenderingConcern
        include UploadedImages

        AUDITED = %w[name slug description kind sort_order is_active rules].freeze
        PREVIEW_SIZE = 12

        before_action :require_store_team!
        before_action :set_collection, only: [:show, :update, :destroy]

        # GET /api/v1/admin/collections
        def index
          collections = Collection.where(org_id: current_store.id).order(:name).with_attached_image
          render_success({ data: CollectionBlueprint.render_as_hash(collections, view: :admin), sort_orders: Collection::SORT_ORDERS })
        end

        # GET /api/v1/admin/collections/:id
        # Manual: every hand-picked product (including inactive ones, so they can be removed).
        # Automatic: the first matching products.
        def show
          render_success(collection_payload(@collection))
        end

        # POST /api/v1/admin/collections (JSON, or multipart with an image)
        def create
          collection = Collection.new(collection_attributes.merge(org_id: current_store.id))
          save_collection(collection, action: "collection.created", status: :created)
        end

        # PATCH /api/v1/admin/collections/:id
        def update
          @collection.assign_attributes(collection_attributes)
          save_collection(@collection, action: "collection.updated", status: :ok)
        end

        # DELETE /api/v1/admin/collections/:id
        def destroy
          if HomepageSection.where(org_id: current_store.id, kind: "collection").any? { |s| s.settings["collection_id"].to_i == @collection.id }
            return render_error("common.operation_failed", "This collection is on the homepage. Remove that section first.", :unprocessable_entity)
          end

          Collection.transaction do
            ActivityEvent.record!(action: "collection.deleted", actor: current_user, subject: @collection, store: current_store,
                                  metadata: { name: @collection.name, slug: @collection.slug })
            @collection.destroy!
          end
          render_success(nil, "common.deleted", "Collection deleted")
        end

        # POST /api/v1/admin/collections/preview  { collection: { kind: "automatic", rules: {...}, sort_order } }
        # How many products unsaved rules match, and the first few.
        def preview
          collection = Collection.new(collection_attributes.merge(org_id: current_store.id, name: "Preview", kind: "automatic"))
          collection.sort_order = "newest" if collection.sort_order == "manual"
          collection.validate
          problems = collection.errors.full_messages_for(:rules) + collection.errors.full_messages_for(:sort_order)
          return render_error("common.validation_error", problems.to_sentence, :unprocessable_entity) if problems.any?

          scope = collection.products_scope
          render_success({ count: scope.count(:id), products: ProductBlueprint.render_as_hash(scope.limit(PREVIEW_SIZE).to_a) })
        end

        private

        def set_collection
          @collection = Collection.where(org_id: current_store.id).find_by(id: params[:id])
          render_error("common.not_found", "Collection not found", :not_found) unless @collection
        end

        def collection_params
          params.require(:collection).permit(
            :name, :slug, :description, :kind, :sort_order, :is_active, :image, :remove_image,
            product_ids: [],
            rules: [:min_price, :max_price, :attribute_key, :attribute_value, :added_within_days, :in_stock_only, { category_ids: [] }]
          )
        end

        def collection_attributes
          collection_params.except(:image, :remove_image, :product_ids).to_h.tap do |attributes|
            attributes["rules"] = {} if attributes["kind"] == "manual"
          end
        end

        def save_collection(collection, action:, status:)
          before = audit_snapshot(collection)
          products_before = collection.persisted? ? collection.collection_products.includes(:product).map { |cp| cp.product.name } : []

          upload = nil
          if collection_params[:image].present?
            upload, error = prepare_image_upload(collection_params[:image], label: "collection image")
            return render_image_error(error) if error
          end

          saved = Collection.transaction do
            raise ActiveRecord::Rollback unless collection.save

            collection.image.attach(upload) if upload
            collection.image.purge_later if upload.nil? && ActiveModel::Type::Boolean.new.cast(collection_params[:remove_image]) && collection.image.attached?
            collection.replace_products!(collection_params[:product_ids]) if collection.manual? && collection_params.key?(:product_ids)
            collection.collection_products.reset

            products_after = collection.manual? ? collection.collection_products.includes(:product).map { |cp| cp.product.name } : []
            record_activity(collection, action, before, products_before, products_after)
            true
          end

          if saved
            render_success(collection_payload(collection.reload), status == :created ? "common.created" : "common.updated", nil, status)
          else
            handle_response(collection)
          end
        end

        def record_activity(collection, action, before, products_before, products_after)
          changes = ActivityEvent.diff(before, audit_snapshot(collection))
          metadata = {
            products_added: (products_after - products_before).presence,
            products_removed: (products_before - products_after).presence,
          }.compact
          return if action == "collection.updated" && changes.empty? && metadata.empty? && !collection_params.key?(:image)

          metadata[:image] = "replaced" if collection_params[:image].present?
          ActivityEvent.record!(action: action, actor: current_user, subject: collection, store: current_store,
                                changes: changes, metadata: metadata)
        end

        # The audited fields as saved in the database (before unsaved changes), or as they are now
        # once saved.
        def audit_snapshot(collection)
          return {} if collection.new_record?

          AUDITED.index_with { |attribute| collection.attribute_in_database(attribute) }
                 .tap { |snapshot| snapshot["rules"] = snapshot["rules"].to_h }
        end

        def collection_payload(collection)
          payload = CollectionBlueprint.render_as_hash(collection, view: :admin)
          if collection.manual?
            products = Product.where(id: collection.collection_products.select(:product_id))
                              .includes(:variants, images_attachments: :blob).index_by(&:id)
            ordered = collection.collection_products.filter_map { |cp| products[cp.product_id] }
            payload.merge(products: ProductBlueprint.render_as_hash(ordered))
          else
            payload.merge(products: ProductBlueprint.render_as_hash(collection.products_scope.limit(PREVIEW_SIZE).to_a))
          end
        end
      end
    end
  end
end
