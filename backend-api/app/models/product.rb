class Product < ApplicationRecord
  include Rails.application.routes.url_helpers
  belongs_to :organization, class_name: "Organization", foreign_key: :org_id, inverse_of: :products
  # Optional only while the product is a draft (see draft?).
  belongs_to :category, optional: true

  # The product's URL (/products/linen-shirt), unique within the store. Made from the name when
  # the product is created and then kept, like Shopify's handles, so links and search rankings
  # survive renames; history keeps any earlier slug redirecting.
  # The API addresses records by id (routes: :default keeps to_param the id); the storefront
  # builds the slug URLs itself.
  extend FriendlyId
  friendly_id :name, use: [:sequentially_slugged, :scoped, :history], scope: :organization, routes: :default

  has_many :variants, class_name: "ProductVariant", dependent: :destroy
  # Specifications, in the order they were added.
  has_many :product_attributes, -> { order(:id) }, class_name: "ProductAttribute", dependent: :destroy, inverse_of: :product
  has_many :cart_items, dependent: :destroy
  has_many :order_items, dependent: :restrict_with_error
  has_many :collection_products, dependent: :delete_all
  has_many :reviews, dependent: :destroy
  has_many :wishlist_items, dependent: :delete_all
  has_many_attached :images

  def recalculate_rating_aggregates!
    with_lock do
      approved_reviews = reviews.approved
      count = approved_reviews.count
      avg = count.positive? ? approved_reviews.average(:rating).to_d.round(2, BigDecimal::ROUND_HALF_UP).to_f : 0.0

      update_columns( # rubocop:disable Rails/SkipsModelValidations -- cached rating; must not trigger the product's search and embedding callbacks
        reviews_count: count,
        average_rating: avg
      )
    end
  end

  def to_embedding_document
    ::Ai::ProductDocumentBuilder.build(self)
  end

  def calculate_embedding_source_hash
    ::Ai::ProductDocumentBuilder.source_hash(self)
  end

  def never_embedded?
    embedding.blank? && embedded_at.blank? && embedding_source_hash.blank?
  end

  def embedding_eligible?
    ::Ai::ProductDocumentBuilder.eligible?(self)
  end

  def embedding_synced?(target_model = nil)
    model_match = target_model.present? ? (embedding_model == target_model) : embedding_model.present?
    embedding.present? && embedded_at.present? && embedding_source_hash.present? && model_match && embedding_source_hash == calculate_embedding_source_hash
  end

  def embedding_stale?(target_model = nil)
    !embedding_synced?(target_model)
  end

  accepts_nested_attributes_for :variants, allow_destroy: true, reject_if: :all_blank
  accepts_nested_attributes_for :product_attributes, allow_destroy: true, reject_if: :all_blank

  STATUSES = %w[active inactive archived draft].freeze
  # A product can be chosen by up to two things (colour and size), each at most this long.
  MAX_OPTIONS = 2
  MAX_OPTION_NAME_LENGTH = 30
  # Fewer units than this across a product's variants, but some, is "low stock" (the admin
  # Products summary). Keep equal to LOW_STOCK_THRESHOLD in web-app/src/constants.ts.
  LOW_STOCK_THRESHOLD = 20
  MAX_SPECIFICATIONS = 30

  validates :name, presence: true
  validates :status, inclusion: { in: STATUSES, message: "%{value} is not a valid status" }

  # The admin Products summary over this relation: how many are active, low on stock, or out of
  # stock. Stock is the sum over all of a product's variants; a draft isn't for sale yet, so it
  # isn't "out of stock".
  def self.stock_summary
    stock = "COALESCE((SELECT SUM(stock) FROM product_variants WHERE product_variants.product_id = products.id), 0)"
    active, low, out = pick(
      Arel.sql("COUNT(*) FILTER (WHERE products.status = 'active')"),
      Arel.sql("COUNT(*) FILTER (WHERE #{stock} > 0 AND #{stock} < #{LOW_STOCK_THRESHOLD.to_i})"),
      Arel.sql("COUNT(*) FILTER (WHERE products.status <> 'draft' AND #{stock} = 0)")
    )
    { active_count: active, low_stock_count: low, out_of_stock_count: out }
  end
  # Other products on sale from the same category, for "You may also like": the ones in stock
  # first, then the best rated, then the newest. None for a product without a category.
  def related_products(limit)
    return Product.none if category_id.blank?

    on_sale = ProductVariant.where(is_active: true)
    in_stock = on_sale.where("product_variants.stock > 0")
    Product.where(org_id: org_id, status: "active", category_id: category_id)
           .where.not(id: id)
           .where(id: on_sale.select(:product_id))
           .order(Arel.sql("CASE WHEN products.id IN (#{in_stock.select(:product_id).to_sql}) THEN 0 ELSE 1 END"),
                  average_rating: :desc, reviews_count: :desc, id: :desc)
           .limit(limit)
  end

  # GST rate as a fraction (0.05 = 5%). nil = use the store default rate. Must be one of the
  # official GST rates; the correct one for a product follows from its HSN classification.
  validate :gst_rate_is_official, if: -> { gst_rate.present? }
  validates :hsn_code, format: { with: /\A\d{4,8}\z/, message: "must be 4 to 8 digits" }, allow_blank: true

  attr_accessor :remove_image
  before_validation :sanitize_description
  before_validation :tidy_option_names
  before_save :purge_images_if_requested
  after_commit :refresh_search_terms!, on: [:create, :update], if: -> { previously_new_record? || saved_change_to_category_id? }
  after_commit :enqueue_embedding_sync, on: [:create, :update]
  after_commit :enqueue_search_index_sync, on: [:create, :update, :destroy], if: :search_index_stale?
  after_commit :enqueue_catalog_words_refresh, on: [:create, :update, :destroy], if: :catalog_words_stale?

  # A draft is work in progress: it needs a name, and anything else filled in must be valid,
  # but the category and variants can come later. Drafts are never shown to shoppers; setting
  # a product to any other status checks everything.
  validates :category, presence: true, unless: :draft?
  validate :must_have_at_least_one_variant, unless: :draft?
  validate :variant_skus_are_distinct
  validate :option_names_are_valid
  validate :variant_names_follow_option_names
  validate :category_belongs_to_same_organization
  validate :validate_image_attachments
  validate :specifications_are_distinct

  # Only new records (or ones without a slug) get one; renaming keeps the URL.
  def draft?
    status == "draft"
  end

  def should_generate_new_friendly_id?
    slug.blank?
  end

  # Variant names that say nothing about the product, left out of its search terms.
  GENERIC_VARIANT_NAMES = %w[default standard].freeze

  # The shopping assistant's keyword index (search_vector, a generated column) reads the name,
  # the description and search_terms: the category and its parent, the attributes and the active
  # variants' names. search_terms is rebuilt in one UPDATE for the given products, written only
  # where it changed; callbacks here and on Category, ProductAttribute and ProductVariant keep it
  # current whether or not the assistant is enabled.
  def self.refresh_search_terms(product_ids)
    product_ids = Array(product_ids)
    return if product_ids.empty?

    changed = connection.exec_update(sanitize_sql_array([REFRESH_SEARCH_TERMS_SQL, { ids: product_ids, generic_names: GENERIC_VARIANT_NAMES }]))
    enqueue_search_index_sync(product_ids)
    enqueue_catalog_words_refresh(where(id: product_ids).distinct.pluck(:org_id)) if changed.positive?
  end

  # The spell corrector's word list (CatalogWord) is built from names and search terms. Changes
  # within a minute share one refresh: the first queues it, the rest find it already queued.
  CATALOG_WORDS_DELAY = 1.minute

  def self.enqueue_catalog_words_refresh(org_ids)
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?

    Array(org_ids).uniq.each do |org_id|
      next unless Rails.cache.write("catalog_words/queued/#{org_id}", true, expires_in: CATALOG_WORDS_DELAY, unless_exist: true)

      RefreshCatalogWordsJob.set(wait: CATALOG_WORDS_DELAY).perform_later(org_id)
    end
  end

  # Typesense search (ProductSearchIndex) indexes the name, description, status and search_terms.
  def self.enqueue_search_index_sync(product_ids)
    return unless ProductSearchIndex.enabled?

    ActiveJob.perform_all_later(Array(product_ids).map { |id| SyncProductSearchIndexJob.new(id) })
  end

  REFRESH_SEARCH_TERMS_SQL = <<~SQL.squish
    UPDATE products p SET search_terms = t.terms
    FROM (
      SELECT p2.id, nullif(concat_ws(' ', c.name, parent.name,
        (SELECT string_agg(a.key || ' ' || a.value, ' ' ORDER BY a.id)
           FROM product_attributes a WHERE a.product_id = p2.id),
        (SELECT string_agg(v.name, ' ' ORDER BY v.id) FROM product_variants v
           WHERE v.product_id = p2.id AND v.is_active AND lower(trim(v.name)) NOT IN (:generic_names))
      ), '') AS terms
      FROM products p2
      LEFT JOIN categories c ON c.id = p2.category_id
      LEFT JOIN categories parent ON parent.id = c.parent_id
      WHERE p2.id IN (:ids)
    ) t
    WHERE p.id = t.id AND p.search_terms IS DISTINCT FROM t.terms
  SQL

  def refresh_search_terms!
    self.class.refresh_search_terms(id)
  end

  def enqueue_search_index_sync
    self.class.enqueue_search_index_sync(id)
  end

  def enqueue_catalog_words_refresh
    self.class.enqueue_catalog_words_refresh(org_id)
  end

  def catalog_words_stale?
    destroyed? || previously_new_record? || saved_change_to_name? || saved_change_to_status?
  end

  def search_index_stale?
    destroyed? || previously_new_record? || saved_change_to_name? || saved_change_to_description? || saved_change_to_status?
  end

  private

  # At most MAX_SPECIFICATIONS, and each name once (ignoring case): "Material" twice would show
  # two rows and make collection rules ambiguous.
  def specifications_are_distinct
    kept = product_attributes.reject(&:marked_for_destruction?)
    errors.add(:base, "A product can have at most #{MAX_SPECIFICATIONS} specifications.") if kept.size > MAX_SPECIFICATIONS
    repeated = kept.map { |a| a.key.to_s.squish.downcase }.reject(&:empty?).tally.select { |_, count| count > 1 }.keys
    return if repeated.empty?

    names = kept.map { |a| a.key.to_s.squish }.uniq { |key| key.downcase }.select { |key| repeated.include?(key.downcase) }
    errors.add(:base, "Specification #{names.to_sentence} is listed more than once.")
  end

  def gst_rate_is_official
    return if GstCalculator.allowed_rate?(gst_rate)

    allowed = GstCalculator::ALLOWED_RATES.map { |r| "#{(r * 100).to_s('F').sub(/\.0\z/, '')}%" }.join(", ")
    errors.add(:gst_rate, "must be an official GST rate (#{allowed})")
  end

  def enqueue_embedding_sync
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?

    if previously_new_record?
      return unless embedding_eligible?
    else
      return unless embedding_eligible? || saved_change_to_status?
      return unless embedding_relevant_change?
    end

    GenerateProductEmbeddingJob.perform_later(id)
  end

  def embedding_relevant_change?
    saved_change_to_name? ||
      saved_change_to_description? ||
      saved_change_to_category_id? ||
      saved_change_to_status?
  end

  def category_belongs_to_same_organization
    return unless category && org_id
    if category.org_id != org_id
      errors.add(:category, "must belong to the same organization")
    end
  end

  def purge_images_if_requested
    if ActiveModel::Type::Boolean.new.cast(remove_image)
      images.purge if images.attached?
    end
  end

  def must_have_at_least_one_variant
    remaining = variants.reject(&:marked_for_destruction?)
    if remaining.empty?
      errors.add(:base, "Product must have at least one variant")
    end
  end

  # The SKU uniqueness check on each variant only looks at saved rows, so two new variants of
  # this product with the same SKU would both pass it and then hit the database's unique index.
  def variant_skus_are_distinct
    skus = variants.reject(&:marked_for_destruction?).map(&:sku).compact_blank
    skus.tally.each do |sku, count|
      errors.add(:base, "SKU #{sku} is used by more than one variant.") if count > 1
    end
  end

  def tidy_option_names
    self.option_names = Array(option_names).map { |name| name.to_s.squish }.compact_blank
  end

  def option_names_are_valid
    if option_names.size > MAX_OPTIONS
      errors.add(:option_names, "can list at most #{MAX_OPTIONS} options")
    end
    if option_names.any? { |name| name.length > MAX_OPTION_NAME_LENGTH }
      errors.add(:option_names, "must be #{MAX_OPTION_NAME_LENGTH} characters or fewer each")
    end
    if option_names.map(&:downcase).uniq.size != option_names.size
      errors.add(:option_names, "can't repeat a name")
    end
  end

  # With option names set, each variant is named by its choices in the same order ("Black / M"),
  # and no two variants make the same choice: the product page builds its rows from the names.
  def variant_names_follow_option_names
    return if option_names.empty?

    remaining = variants.reject(&:marked_for_destruction?)
    remaining.each do |variant|
      next if variant.option_values.size == option_names.size && variant.option_values.all?(&:present?)

      errors.add(:base, "Variant \"#{variant.name}\" should be named like #{option_names.map { |n| "<#{n}>" }.join(ProductVariant::OPTION_SEPARATOR)}.")
    end
    remaining.map { |variant| variant.option_values.map(&:downcase) }.tally.each do |values, count|
      errors.add(:base, "More than one variant is #{values.join(ProductVariant::OPTION_SEPARATOR)}.") if count > 1
    end
  end

  def sanitize_description
    return if description.blank?
    self.description = HtmlSanitizerService.sanitize(description)
  end

  def validate_image_attachments
    return unless images.attached?

    images.each do |img|
      next if img.blob.blank?

      if img.blob.byte_size > ImageSafetyValidator::MAX_BYTES
        errors.add(:images, "contains a file larger than the maximum permitted size (5MB).")
        next
      end

      begin
        bytes = extract_image_bytes(img)
        if bytes.blank?
          errors.add(:images, "contains an empty or unreadable file.")
          next
        end

        result = ImageSafetyValidator.validate(
          bytes,
          filename: img.blob.filename.to_s,
          declared_type: img.blob.content_type.to_s,
        scan_markup: !image_reencoded?(img)
        )

        unless result[:valid]
          errors.add(:images, "failed file validation: #{result[:error]}")
        end
      rescue StandardError => e
        Rails.logger.warn("Product image validation warning: #{e.message}")
        errors.add(:images, "could not be validated for safety.")
      end
    end
  end

  # Re-encoded by ImageUpload (just now, or when it was first stored): its bytes came from
  # libvips, so the markup scan is skipped (see ImageUpload).
  def image_reencoded?(img)
    attachable = pending_attachable(img)
    return ImageUpload.reencoded?(attachable) if attachable.is_a?(Hash)

    img.blob.metadata[ImageUpload::REENCODED] == true
  end

  # The file a not-yet-saved attachment was built from: blobs line up with attachables one to
  # one (matching by filename would check the wrong file when two share a name).
  def pending_attachable(img)
    change = attachment_changes[img.name.to_s]
    return unless change.respond_to?(:blob) || change.respond_to?(:blobs)

    attachables = change.respond_to?(:attachables) ? change.attachables : [change.attachable]
    blobs = change.respond_to?(:blobs) ? change.blobs : [change.blob]
    index = blobs.index { |blob| blob.equal?(img.blob) }
    index && attachables[index]
  end

  def extract_image_bytes(img)
    matching = pending_attachable(img)
    if matching
      io = matching.is_a?(Hash) ? matching[:io] : matching
      if io.respond_to?(:read)
        io.rewind if io.respond_to?(:rewind)
        bytes = io.read(ImageSafetyValidator::MAX_BYTES + 1)
        io.rewind if io.respond_to?(:rewind)
        return bytes
      end
    end

    if img.blob.service.exist?(img.blob.key)
      img.blob.download
    end
  rescue StandardError
    nil
  end
end
