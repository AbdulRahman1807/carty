# frozen_string_literal: true

module ProductCsv
  # The store's whole catalogue as a product spreadsheet: every product in any status, one row
  # per variant, products by name and variants by id.
  class Exporter
    def initialize(store)
      @store = store
    end

    def to_csv
      BOM + CSV.generate do |csv|
        csv << HEADERS
        products.each do |product|
          # A product with no variants (a draft) still gets its row.
          variants = product.variants.sort_by(&:id).presence || [nil]
          variants.each_with_index do |variant, index|
            csv << row(product, variant, first: index.zero?).map { |value| ProductCsv.escape_formula(value) }
          end
        end
      end
    end

    private

    def products
      Product.where(org_id: @store.id).includes(:variants, :product_attributes).with_attached_images.order(:name, :id)
    end

    def row(product, variant, first:)
      # The handle on every row (it groups the variants); the product's other columns on its first.
      product_columns = first ? product_values(product) : [product.slug] + Array.new(6)
      product_columns + variant_values(variant) + [first ? specifications(product) : nil, first ? image_links(product) : nil]
    end

    def variant_values(variant)
      return Array.new(6) unless variant

      [variant.name, variant.sku, Inr.decimal(variant.price), variant.mrp && Inr.decimal(variant.mrp), variant.stock,
       variant.is_active != false ? "TRUE" : "FALSE",]
    end

    def product_values(product)
      [product.slug, product.name, product.description, category_paths[product.category_id], product.status,
       gst_percent(product.gst_rate), product.hsn_code,]
    end

    # 0.05 -> "5", 0.0025 -> "0.25"; blank means the store's default rate.
    def gst_percent(rate)
      return nil if rate.nil?

      (rate * 100).to_s("F").sub(/\.0\z/, "")
    end

    def specifications(product)
      product.product_attributes.map { |attribute| "#{attribute.key}#{SPECIFICATION_SEPARATOR} #{attribute.value}" }.join("\n").presence
    end

    def image_links(product)
      if product.images.attached?
        product.images.attachments.map { |attachment| ResponsiveImage.new(attachment, :product).as_json[:url] }.join("\n")
      else
        product.image_url
      end
    end

    # Category id -> "Parent > Child", from one query.
    def category_paths
      @category_paths ||= begin
        categories = Category.where(org_id: @store.id).index_by(&:id)
        categories.transform_values do |category|
          names = []
          seen = Set.new
          while category && seen.add?(category.id)
            names.unshift(category.name)
            category = categories[category.parent_id]
          end
          names.join(CATEGORY_SEPARATOR)
        end
      end
    end
  end
end
