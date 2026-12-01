class Category < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id, inverse_of: :categories

  # The category page's URL (/categories/shirts), unique within the store; see Product.
  extend FriendlyId
  friendly_id :name, use: [:sequentially_slugged, :scoped, :history], scope: :organization, routes: :default

  belongs_to :parent, class_name: "Category", optional: true
  has_many :children, class_name: "Category", foreign_key: :parent_id, dependent: :destroy, inverse_of: :parent
  has_one_attached :image
  has_many :products, dependent: :destroy

  attr_accessor :remove_image
  before_save :purge_image_if_requested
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

  private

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
        declared_type: image.blob.content_type.to_s
      )

      unless result[:valid]
        errors.add(:image, "failed file validation: #{result[:error]}")
      end
    rescue StandardError => e
      Rails.logger.warn("Category image validation warning: #{e.message}")
      errors.add(:image, "could not be validated for safety.")
    end
  end

  def extract_image_bytes(img)
    change = attachment_changes[img.name.to_s]
    if change
      attachables = change.respond_to?(:attachables) ? change.attachables : [change.attachable]
      matching = attachables.find do |att|
        att_blob = att.is_a?(ActiveStorage::Blob) ? att : nil
        filename = att.is_a?(Hash) ? att[:filename] : (att.respond_to?(:original_filename) ? att.original_filename : nil)
        att_blob == img.blob || filename == img.blob.filename.to_s
      end
      if matching
        io = matching.is_a?(Hash) ? matching[:io] : matching
        if io.respond_to?(:read)
          io.rewind if io.respond_to?(:rewind)
          bytes = io.read(ImageSafetyValidator::MAX_BYTES + 1)
          io.rewind if io.respond_to?(:rewind)
          return bytes
        end
      end
    end

    if img.blob.service.exist?(img.blob.key)
      img.blob.download
    end
  rescue StandardError
    nil
  end
end
