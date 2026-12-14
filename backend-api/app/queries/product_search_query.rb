# frozen_string_literal: true

class ProductSearchQuery
  DEFAULT_PER_PAGE = 10
  MAX_PER_PAGE = 100
  DEFAULT_AUTOCOMPLETE_LIMIT = 8
  MAX_AUTOCOMPLETE_LIMIT = 20

  attr_reader :relation, :params, :current_user, :current_store
  alias_method :current_org, :current_store

  def initialize(relation = Product.all, params = {}, current_user: nil, current_store: nil, current_org: nil)
    @relation = relation
    @params = params.is_a?(ActionController::Parameters) ? params.to_unsafe_h : (params || {}).to_h.with_indifferent_access
    @current_user = current_user
    @current_store = current_store || current_org || Current.store
  end

  def call
    scope = relation

    scope = apply_org_scope(scope)
    scope = apply_status_filter(scope)
    scope = apply_search_filter(scope)
    scope = apply_ids_filter(scope)
    scope = apply_category_filter(scope)
    scope = apply_price_and_stock_filter(scope)
    scope = apply_field_filters(scope)
    scope = apply_rating_filter(scope)
    scope = apply_sorting(scope)
    scope = apply_eager_loading(scope)

    scope
  end

  # What a shopper can filter by: each shopper filter field's values, with how many products have
  # each among those every other filter leaves in. A field's own pick is left out of its counts,
  # which would otherwise show only the picked value; a picked value is listed even at none.
  def field_facets
    return [] if shopper_filters.empty?

    # Built once: running the search again for each field would repeat its search engine request.
    unfiltered = self.class.new(relation, params.except("spec", "page", "per_page", "sort", "order"),
                                current_user: current_user, current_store: current_store).call.except(:includes, :order)

    shopper_filters.filter_map do |field|
      others = field_picks.except(field).reduce(unfiltered) { |scope, (other, values)| with_field_value(scope, other, values) }
      facet_for(field, others)
    end
  end

  def page
    p = params[:page].to_i
    p > 0 ? p : 1
  end

  def per_page
    pp = params[:per_page].to_i
    if pp <= 0
      DEFAULT_PER_PAGE
    else
      [pp, MAX_PER_PAGE].min
    end
  end

  def self.autocomplete(term, current_store: nil, current_org: nil, limit: DEFAULT_AUTOCOMPLETE_LIMIT)
    return [] if term.blank? || term.to_s.strip.length < 2

    store = current_store || current_org || Current.store
    return [] if store.blank?

    cleaned_term = term.to_s.strip
    sanitized = ActiveRecord::Base.sanitize_sql_like(cleaned_term)
    effective_limit = [[limit.to_i, 1].max, MAX_AUTOCOMPLETE_LIMIT].min

    scope = Product.where(status: "active", org_id: store.id)
                   .includes(:category, :variants, images_attachments: :blob)

    ids = ProductSearchIndex.search_ids(cleaned_term, org_id: store.id, statuses: ["active"], limit: effective_limit)
    return scope.where(id: ids).order(relevance_order(ids)) if ids

    exact_pattern = sanitized
    prefix_pattern = "#{sanitized}%"
    substring_pattern = "%#{sanitized}%"

    scope.where("products.name ILIKE :sub OR products.description ILIKE :sub", sub: substring_pattern)
         .order(
           Arel.sql(
             ActiveRecord::Base.sanitize_sql_array([
               "CASE " \
               "WHEN LOWER(products.name) = LOWER(?) THEN 1 " \
               "WHEN LOWER(products.name) ILIKE LOWER(?) THEN 2 " \
               "ELSE 3 END, products.name ASC, products.id ASC",
               exact_pattern,
               prefix_pattern,
             ])
           )
         )
         .limit(effective_limit)
  end

  # Keeps rows in the order of ids (best match first).
  def self.relevance_order(ids)
    Arel.sql(ActiveRecord::Base.sanitize_sql_array(["array_position(ARRAY[?]::bigint[], products.id)", ids.presence || [0]]))
  end

  private

  def apply_org_scope(scope)
    store = current_store || Current.store
    if store.present?
      scope.where(org_id: store.id)
    else
      scope.none
    end
  end

  def apply_status_filter(scope)
    statuses = visible_statuses
    statuses ? scope.where(status: statuses) : scope
  end

  # The statuses listed, or nil for all of them.
  def visible_statuses
    is_admin = current_user.present? && current_user.respond_to?(:store_team?) && current_user.store_team?
    status_param = params[:status].to_s.strip.downcase

    # Live products unless the store team asks for others (the admin product list sends
    # status=all): a team member browsing the shop sees what shoppers see, no drafts.
    if is_admin && status_param.present?
      case status_param
      when "all"
        nil
      when "active", "inactive", "archived", "draft"
        [status_param]
      else
        ["active"]
      end
    else
      ["active"]
    end
  end

  def apply_search_filter(scope)
    query_str = (params[:search] || params[:q]).to_s.strip
    return scope if query_str.blank?

    store = current_store || Current.store
    ids = store && ProductSearchIndex.search_ids(query_str, org_id: store.id, statuses: visible_statuses)
    if ids
      scope = scope.where(id: ids)
      # Best match first, unless the shopper picked a sort.
      return sort_option.present? ? scope : scope.order(self.class.relevance_order(ids))
    end

    sanitized = ActiveRecord::Base.sanitize_sql_like(query_str)
    term = "%#{sanitized}%"

    scope = scope.where(
      "products.name ILIKE :term OR products.description ILIKE :term OR word_similarity(:raw, products.name) >= 0.42",
      term: term,
      raw: query_str
    )
    # Best match first, unless the shopper picked a sort (as with Typesense above).
    return scope if sort_option.present?

    scope.order(
      Arel.sql(
        ActiveRecord::Base.sanitize_sql_array([
          "CASE " \
          "WHEN LOWER(products.name) = LOWER(?) THEN 1 " \
          "WHEN LOWER(products.name) ILIKE LOWER(?) THEN 2 " \
          "WHEN products.name ILIKE ? THEN 3 " \
          "WHEN word_similarity(?, products.name) >= 0.42 THEN 4 " \
          "ELSE 5 END ASC, word_similarity(?, products.name) DESC",
          query_str,
          "#{sanitized}%",
          term,
          query_str,
          query_str,
        ])
      )
    )
  end

  # Only these products (ids=3,7,9), as the storefront asks for what a shopper viewed lately.
  # The status filter still applies, so a product no longer on sale is simply left out.
  def apply_ids_filter(scope)
    return scope if params[:ids].blank?

    scope.where(id: parse_ids(params[:ids]).first(MAX_PER_PAGE))
  end

  # By id (category_id / category_ids) or by URL slug (category_slugs, as on /categories/:slug).
  def apply_category_filter(scope)
    category_ids = parse_ids(params[:category_id] || params[:category_ids])
    slugs = parse_string_list(params[:category_slugs])
    if slugs.any?
      store = current_store || Current.store
      category_ids += Category.where(org_id: store&.id, slug: slugs).pluck(:id)
      return scope.none if category_ids.empty?
    end
    return scope if category_ids.empty?

    # A category's page lists its subcategories' products too, at any depth.
    scope.where(category_id: Category.with_descendant_ids(category_ids))
  end

  # Price (min_price, max_price) and availability (in_stock), which both live on ProductVariant.
  # A price range with in_stock=true must be met by one active variant, so a product isn't listed
  # for a sold-out variant in the range plus an in-stock one outside it. in_stock=false lists the
  # products with no variant in stock.
  def apply_price_and_stock_filter(scope)
    min_price = parse_decimal(params[:min_price])
    max_price = parse_decimal(params[:max_price])
    in_stock = parse_boolean(params[:in_stock])
    active = ProductVariant.where(is_active: true)
    stocked = active.where("product_variants.stock > 0")

    if min_price || max_price || in_stock
      variants = in_stock ? stocked : active
      variants = variants.where(product_variants: { price: min_price.. }) if min_price
      variants = variants.where(product_variants: { price: ..max_price }) if max_price
      scope = scope.where(id: variants.select(:product_id))
    end
    scope = scope.where.not(id: stocked.select(:product_id)) if in_stock == false

    scope
  end

  # spec[<field key>][]=a: any of a field's picked values, and every field picked. Repeated
  # parameters, as a value can have a comma in it.
  def apply_field_filters(scope)
    field_picks.reduce(scope) { |filtered, (field, values)| with_field_value(filtered, field, values) }
  end

  def with_field_value(scope, field, values)
    scope.where(id: ProductAttribute.where(product_field_id: field.id)
                                    .where("LOWER(product_attributes.value) IN (?)", values)
                                    .select(:product_id))
  end

  def shopper_filters
    @shopper_filters ||= current_store ? ProductField.where(org_id: current_store.id, filterable: true).ordered.to_a : []
  end

  # { field => lowercased values } for the address's picks; anything else in it is ignored.
  def field_picks
    @field_picks ||= begin
      picked = params["spec"].is_a?(Hash) ? params["spec"] : {}
      shopper_filters.filter_map do |field|
        values = parse_values(picked[field.key])
        [field, values] if values.any?
      end.to_h
    end
  end

  def facet_for(field, products)
    counts = ProductAttribute.where(product_field_id: field.id, product_id: products.select(:id))
                             .group("LOWER(product_attributes.value)").count
    picked = field_picks.fetch(field, [])
    values = field.choices.filter_map do |choice|
      count = counts.fetch(choice.downcase, 0)
      { value: choice, count: count } if count.positive? || picked.include?(choice.downcase)
    end
    { key: field.key, label: field.label, values: values } if values.any?
  end

  # Each entry whole, unlike parse_string_list, which splits on commas.
  def parse_values(value)
    Array(value).grep(String).map { |item| item.strip.downcase }.compact_blank
  end

  # "4 stars and up": the product's average rating, rounded as shown.
  def apply_rating_filter(scope)
    minimum = params[:min_rating].to_i
    return scope unless minimum.between?(1, 5)

    scope.where(products: { average_rating: minimum.. })
  end

  def sort_option
    (params[:sort] || params[:order]).to_s.strip.downcase
  end

  def apply_sorting(scope)
    case sort_option
    when "price_asc", "price_low_to_high"
      aggregate_subquery = ProductVariant.where(is_active: true)
                                         .group(:product_id)
                                         .select("product_variants.product_id, MIN(product_variants.price) AS sort_price")
      scope.joins("LEFT JOIN (#{aggregate_subquery.to_sql}) AS vp ON vp.product_id = products.id")
           .order(Arel.sql("vp.sort_price ASC NULLS LAST, products.id ASC"))

    when "price_desc", "price_high_to_low"
      aggregate_subquery = ProductVariant.where(is_active: true)
                                         .group(:product_id)
                                         .select("product_variants.product_id, MAX(product_variants.price) AS sort_price")
      scope.joins("LEFT JOIN (#{aggregate_subquery.to_sql}) AS vp ON vp.product_id = products.id")
           .order(Arel.sql("vp.sort_price DESC NULLS LAST, products.id DESC"))

    when "best_selling"
      # Units sold in paid orders over the last 90 days; products that haven't sold come last,
      # newest first.
      sales = OrderItem.joins(:order)
                       .where(orders: { payment_status: %w[paid partially_refunded], created_at: 90.days.ago.. })
                       .group(:product_id)
                       .select("order_items.product_id, SUM(order_items.quantity) AS units_sold")
      scope.joins("LEFT JOIN (#{sales.to_sql}) AS sales ON sales.product_id = products.id")
           .order(Arel.sql("COALESCE(sales.units_sold, 0) DESC, products.created_at DESC, products.id DESC"))

    when "rating"
      # Best average first; unreviewed products (average 0) come last, more reviews break ties.
      scope.order(Arel.sql("products.average_rating DESC, products.reviews_count DESC, products.id DESC"))

    when "oldest", "created_at_asc"
      scope.order(Arel.sql("products.created_at ASC, products.id ASC"))

    when "name_asc"
      scope.order(Arel.sql("products.name ASC, products.id ASC"))

    when "name_desc"
      scope.order(Arel.sql("products.name DESC, products.id DESC"))

    else
      # Default: newest with deterministic tie-breaker
      # Note: 'popularity' falls back to newest.
      scope.order(Arel.sql("products.created_at DESC, products.id DESC"))
    end
  end

  def apply_eager_loading(scope)
    scope.includes(:variants, :product_attributes, category: { image_attachment: :blob }, images_attachments: :blob)
  end

  def parse_ids(value)
    items = value.is_a?(Array) ? value : value.to_s.split(",")
    items.map { |item| item.to_s.strip.to_i }.reject { |id| id <= 0 }
  end

  # true, false, or nil when absent or not recognised.
  def parse_boolean(value)
    case value.to_s.strip.downcase
    when "true", "1", "yes" then true
    when "false", "0", "no" then false
    end
  end

  def parse_decimal(value)
    return nil if value.blank?

    str = value.to_s.strip
    return nil unless str.match?(/\A\d+(\.\d+)?\z/)

    dec = BigDecimal(str)
    dec >= 0 ? dec : nil
  rescue ArgumentError, TypeError
    nil
  end

  def parse_string_list(value)
    items = value.is_a?(Array) ? value : value.to_s.split(",")
    items.map { |item| item.to_s.strip.downcase }.compact_blank
  end
end
