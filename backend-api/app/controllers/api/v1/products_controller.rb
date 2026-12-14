module Api
  module V1
    class ProductsController < ApplicationController
      include Authorization
      include Crudable

      allow_unauthenticated_access only: [:index, :show, :autocomplete, :related, :facets]
      # Records are found by slug or id within this store (set_resource); each action authorizes.
      before_action :refuse_draft_store, only: [:index, :show, :autocomplete, :related, :facets]
      # Two saves claiming the same SKU at the same moment both pass the model's check; the
      # database's unique index stops the second, which gets the same message as a plain duplicate.
      rescue_from ActiveRecord::RecordNotUnique, with: :render_duplicate_sku

      # GET /api/v1/products/facets: the fields to filter by, with their values counted among the other filters' results.
      def facets
        query = ::ProductSearchQuery.new(model_class.all, params, current_user: current_user, current_store: current_store)
        render_success({ fields: query.field_facets })
      end

      def index
        authorize! :read, Product
        query = ::ProductSearchQuery.new(
          model_class.all,
          params,
          current_user: current_user,
          current_store: current_store
        )

        products = query.call.paginate(
          page: query.page,
          per_page: query.per_page
        )

        meta = {
          current_page: products.current_page,
          per_page: products.per_page,
          total_pages: products.total_pages,
          total_count: products.total_entries,
        }
        # The admin summary cards count the whole result, not just this page.
        if current_user&.store_team?
          every_match = model_class.where(id: query.call.except(:includes, :order).select(:id))
          meta.merge!(every_match.stock_summary)
        end

        render_success(
          { data: ProductBlueprint.render_as_json(products, include_inactive: store_team?), meta: meta },
          success_response_key
        )
      end

      def autocomplete
        authorize! :read, Product

        suggestions = ::ProductSearchQuery.autocomplete(
          params[:q] || params[:search],
          current_store: current_store,
          limit: params[:limit] || ::ProductSearchQuery::DEFAULT_AUTOCOMPLETE_LIMIT
        )

        serialized = suggestions.map do |product|
          active_variants = product.variants.select(&:is_active)
          prices = active_variants.map(&:price).compact
          min_price = prices.min
          max_price = prices.max

          thumbnail_url = if product.images.attached?
                            ResponsiveImage.new(product.images.attachments.first, :product).as_json[:thumbnail_url]
          else
                            product.image_url
          end

          {
            id: product.id,
            slug: product.slug,
            name: product.name,
            category_id: product.category_id,
            category_name: product.category&.name,
            min_price: min_price,
            max_price: max_price,
            image_url: thumbnail_url,
          }
        end

        render_success(serialized, success_response_key)
      end

      # GET /api/v1/products/:slug (an id still works for old links; the response has the slug)
      def show
        authorize! :read, @resource
        render_success(ProductBlueprint.render_as_json(@resource, include_inactive: store_team?, product_page: true), success_response_key)
      end

      RELATED_LIMIT = 8
      MAX_RELATED_LIMIT = 12

      # GET /api/v1/products/:id/related: other products on sale from the same category. Only
      # what shoppers can buy, even for the store team (who may open drafts by their address).
      def related
        # Loaded here, not with a second before_action :set_resource, which would replace the one
        # Crudable sets for show, update and destroy.
        set_resource
        authorize! :read, @resource
        limit = params[:limit].to_i
        limit = RELATED_LIMIT unless limit.positive?
        products = @resource.related_products([limit, MAX_RELATED_LIMIT].min)
                            .includes(:variants, :product_attributes, category: { image_attachment: :blob }, images_attachments: :blob)
        render_success(ProductBlueprint.render_as_json(products), success_response_key)
      end

      def create
        authorize! :create, Product
        product = model_class.new(resource_params.except(:images))
        product.org_id = current_store.id if product.respond_to?(:org_id)

        # All in one call: separate calls leave the earlier files unreadable to validation.
        product.images.attach(resource_params[:images].map { |img| ImageUpload.normalize(img) }) if resource_params[:images].present?

        if product.save
          render_success(
            ProductBlueprint.render_as_json(product, include_inactive: true),
            create_response_key,
            nil,
            :created
          )
        else
          render_record(product)
        end
      end

      def update
        authorize! :update, @resource
        product = @resource
        success = false

        unless image_order_complete?(product)
          return render_error("common.validation_error", "List every photo the product keeps, once, in its new order", :unprocessable_entity)
        end

        Product.transaction do
          # Destroyed, not purged: the file is deleted (purge_later) only once this save commits,
          # so a save that fails keeps the photo and its file.
          delete_ids = resource_params[:delete_image_ids]
          product.images.attachments.where(id: delete_ids).find_each(&:destroy) if delete_ids.present?

          if resource_params[:image_order_ids].present?
            ordered_ids = resource_params[:image_order_ids].map(&:to_i)
            attachments = product.images.attachments.where(id: ordered_ids).index_by(&:id)
            ordered_blobs = ordered_ids.map { |id| attachments[id]&.blob }.compact
            product.images.detach
            ordered_blobs.each do |blob|
              product.images.attach(blob)
            end
          end

          # All in one call: separate calls leave the earlier files unreadable to validation.
          product.images.attach(resource_params[:images].map { |img| ImageUpload.normalize(img) }) if resource_params[:images].present?

          attributes = resource_params.except(:images, :delete_image_ids, :image_order_ids)
          if attributes[:variants_attributes].present?
            rows = StockEdit.reconcile!(product.variants, attributes[:variants_attributes])
            attributes[:variants_attributes] = rows
            refuse_ordered_removals(product, rows)
          end
          if product.errors.empty? && product.update(attributes)
            success = true
          else
            raise ActiveRecord::Rollback
          end
        end

        if success
          product.reload
          render_success(
            ProductBlueprint.render_as_json(product, include_inactive: true),
            success_response_key
          )
        else
          render_error(
            "common.operation_failed",
            product.errors.full_messages,
            :unprocessable_entity
          )
        end
      rescue StockEdit::Conflict => e
        render_error("common.operation_failed", e.message, :conflict)
      end

      # ✅ SAFE DESTROY (FIXED)
      def destroy
        authorize! :destroy, @resource
        product = @resource

        # Business rule: prevent deletion if active orders exist
        if product.variants.joins(:order_items).exists?
          return render_error(
            "common.operation_failed",
            "Cannot delete product with active orders",
            :unprocessable_entity
          )
        end

        if product.destroy
          render_success({}, success_response_key)
        else
          render_error(
            "common.operation_failed",
            product.errors.full_messages,
            :unprocessable_entity
          )
        end
      end


      private

      # An order that left a photo out would detach it without saying so.
      def image_order_complete?(product)
        order = resource_params[:image_order_ids]
        return true if order.blank?

        removed = Array(resource_params[:delete_image_ids]).map(&:to_i)
        order.map(&:to_i).sort == (product.images.attachments.map(&:id) - removed).sort
      end

      # A variant on an order stays, for the order's sake: destroying it would fail, so the save
      # is refused with the reason before it is tried.
      def refuse_ordered_removals(product, rows)
        ids = rows.filter_map { |row| row["id"] if ActiveModel::Type::Boolean.new.cast(row["_destroy"]) }
        product.variants.where(id: ids).where(id: OrderItem.select(:product_variant_id)).order(:id).each do |variant|
          product.errors.add(:base, "#{variant.name} has been ordered, so it can't be removed. Set its stock to 0 to stop selling it.")
        end
      end

      def render_duplicate_sku(error)
        raise error unless error.message.include?("index_product_variants_on_sku")

        render_error("common.operation_failed", ["Variants sku has already been taken"], :unprocessable_entity)
      end

      def model_class
        Product
      end

      # The store team sees sizes that are switched off; shoppers don't (ProductBlueprint).
      def store_team?
        current_user&.store_team? || false
      end

      def resource_params
        params.expect(product: [
          :name,
          :category_id,
          :status,
          :description,
          :gst_rate,
          :hsn_code,
          option_names: [],
          images: [],
          delete_image_ids: [],
          image_order_ids: [],
          # A list of variants: a JSON array, or the form's index-keyed fields (variants_attributes[0][name]).
          variants_attributes: [[
            :id,
            :name,
            :sku,
            :price,
            :mrp,
            :stock,
            # The stock the form loaded, so a save never undoes sales made since (StockEdit).
            :stock_was,
            :is_active,
            :_destroy,
          ]],
          # Specifications, sent the same way (product_attributes_attributes[0][key]).
          product_attributes_attributes: [[:id, :key, :value, :product_field_id, :_destroy]],
        ])
      end

      def set_resource
        @resource = scoped_collection.friendly.find(params.expect(:id))
      end

      def scoped_collection
        target_org = current_store || Current.store
        return model_class.none if target_org.blank?

        scope = model_class.where(org_id: target_org.id)
        is_admin = current_user.present? && current_user.respond_to?(:store_team?) && current_user.store_team?
        scope = scope.where(status: "active") unless is_admin
        scope
      end
    end
  end
end
