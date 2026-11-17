# frozen_string_literal: true

# Everything the storefront homepage shows below the header, in one payload
# (GET /api/v1/storefront/home): the live banners and the homepage sections with their products
# or categories filled in. (The announcement bar shows on every page, so it comes with the
# storefront config: Organization#public_storefront_config.) Sections with nothing to show (an empty or hidden collection, no
# categories yet) are left out.
class StorefrontHome
  def initialize(store, at: Time.current)
    @store = store
    @at = at
  end

  def as_json(*)
    {
      banners: BannerBlueprint.render_as_hash(@store.banners.live(@at).ordered.with_attached_image.with_attached_mobile_image),
      sections: HomepageSection.for_store(@store.id).select(&:is_active).filter_map { |section| render_section(section) },
    }
  end

  private

  def render_section(section)
    base = { id: section.id, kind: section.kind, title: section.title, subtitle: section.subtitle }

    case section.kind
    when "collection"
      collection = @store.collections.active.find_by(id: section.settings["collection_id"])
      return unless collection

      products = collection.products_scope.limit(section.product_limit).to_a
      return if products.empty?

      base.merge(collection: { name: collection.name, slug: collection.slug }, products: ProductBlueprint.render_as_hash(products))
    when "new_arrivals"
      products = ProductSearchQuery.new(Product.all, { sort: "newest" }, current_store: @store).call.limit(section.product_limit).to_a
      return if products.empty?

      base.merge(products: ProductBlueprint.render_as_hash(products))
    when "categories"
      categories = @store.categories.where(is_active: true, parent_id: nil).order(:sort_order, :name).with_attached_image.to_a
      return if categories.empty?

      base.merge(categories: CategoryBlueprint.render_as_hash(categories))
    when "features"
      base.merge(items: section.settings["items"])
    when "promo"
      base.merge(button_label: section.settings["button_label"], link_url: section.settings["link_url"])
    end
  end
end
