class Category < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id, inverse_of: :categories

  # The category page's URL (/categories/shirts), unique within the store; see Product.
  extend FriendlyId
  friendly_id :name, use: [:sequentially_slugged, :scoped, :history], scope: :organization, routes: :default

  belongs_to :parent, class_name: "Category", optional: true
  # Deleting a category never deletes products: one with subcategories, products or coupons is
  # refused until they are moved or deleted. (A coupon left pointing at a deleted category broke
  # checkout for every cart it was tried on.)
  has_many :children, class_name: "Category", foreign_key: :parent_id, dependent: :restrict_with_error, inverse_of: :parent
  has_one_attached :image
  has_many :products, dependent: :restrict_with_error
  has_many :coupons, dependent: :restrict_with_error

  # The order the store dragged them into: position counts from 0 among a parent's categories.
  scope :ordered, -> { order(:position, :name) }

  attr_accessor :remove_image
  before_save :purge_image_if_requested
  # A new category, or one moved under another parent, goes last among its new siblings.
  before_save :place_last, if: -> { new_record? || parent_id_changed? }
  after_commit :refresh_products_search_terms, on: :update, if: -> { saved_change_to_name? || saved_change_to_parent_id? }
  after_commit :sync_products_embedding, on: :update

  validates :name, presence: true
  validate :parent_belongs_to_same_organization
  validate :validate_image_attachment

  # Only new records (or ones without a slug) get one; renaming keeps the URL.
  def should_generate_new_friendly_id?
    slug.blank?
  end

  # These categories and every category under them, at any depth, in one query. UNION (not UNION
  # ALL) drops repeats, so a parent loop can't make it run forever.
  def self.with_descendant_ids(ids)
    ids = Array(ids).map(&:to_i).select(&:positive?).uniq
    return [] if ids.empty?

    connection.select_values(sanitize_sql_array([<<~SQL.squish, ids])).map(&:to_i)
      WITH RECURSIVE tree(id) AS (
        SELECT id FROM categories WHERE id IN (?)
        UNION
        SELECT c.id FROM categories c JOIN tree ON c.parent_id = tree.id
      )
      SELECT id FROM tree
    SQL
  end

  # This category and every category under it, at any depth.
  def self_and_descendant_ids
    self.class.with_descendant_ids(id)
  end

  # This category's siblings: the store's other categories with the same parent.
  def siblings
    self.class.where(org_id: org_id, parent_id: parent_id).where.not(id: id)
  end

  private

  def place_last
    self.position = (siblings.maximum(:position) || -1) + 1
  end

  # Products list their category and its parent among their search terms.
  def refresh_products_search_terms
    Product.refresh_search_terms(Product.where(category_id: self_and_descendant_ids).ids)
  end

  def sync_products_embedding
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?
    return unless saved_change_to_name? || saved_change_to_parent_id?

    category_ids = self_and_descendant_ids
    Product.where(category_id: category_ids, status: "active").find_each do |prod|
      GenerateProductEmbeddingJob.perform_later(prod.id)
    end
  end

  def parent_belongs_to_same_organization
    return unless parent && org_id
    if parent.org_id != org_id
      errors.add(:parent, "must belong to the same organization")
    end
  end

  def purge_image_if_requested
    if ActiveModel::Type::Boolean.new.cast(remove_image)
      image.purge if image.attached?
    end
  end

  def validate_image_attachment
    return unless image.attached? && image.blob.present?

    if image.blob.byte_size > ImageSafetyValidator::MAX_BYTES
      errors.add(:image, "must be smaller than 5MB")
      return
    end

    begin
      bytes = extract_image_bytes(image)
      if bytes.blank?
        errors.add(:image, "contains an empty or unreadable file.")
        return
      end

      result = ImageSafetyValidator.validate(
        bytes,
        filename: image.blob.filename.to_s,
        declared_type: image.blob.content_type.to_s,
        scan_markup: !image_reencoded?(image)
      )

      unless result[:valid]
        errors.add(:image, "failed file validation: #{result[:error]}")
      end
    rescue StandardError => e
      Rails.logger.warn("Category image validation warning: #{e.message}")
      errors.add(:image, "could not be validated for safety.")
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
