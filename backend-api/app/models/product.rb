class Product < ApplicationRecord
  include Rails.application.routes.url_helpers
  belongs_to :organization,class_name:"Organization",foreign_key: :org_id
  belongs_to :category

  has_many :variants, class_name: 'ProductVariant', dependent: :destroy
  has_many :product_attributes, class_name: 'ProductAttribute', dependent: :destroy
  has_many :cart_items, dependent: :destroy
  has_many :order_items, dependent: :destroy
  has_many :reviews, dependent: :destroy
  has_many_attached :images

  def recalculate_rating_aggregates!
    with_lock do
      approved_reviews = reviews.approved
      count = approved_reviews.count
      avg = count.positive? ? approved_reviews.average(:rating).to_d.round(2, BigDecimal::ROUND_HALF_UP).to_f : 0.0

      update_columns(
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

  accepts_nested_attributes_for :variants, allow_destroy: true,reject_if: :all_blank
  accepts_nested_attributes_for :product_attributes, allow_destroy: true,reject_if: :all_blank

  validates :name, presence: true
  validates :org_id, presence: true
  validates :category_id, presence: true
  validates :status, inclusion: { in: %w[active inactive archived], message: "%{value} is not a valid status" }

  attr_accessor :remove_image
  before_save :purge_images_if_requested
  after_commit :enqueue_embedding_sync, on: [:create, :update]

  validate :must_have_at_least_one_variant
  validate :category_belongs_to_same_organization

  private

  def enqueue_embedding_sync
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?

    if previously_new_record?
      return unless embedding_eligible?
    else
      return unless embedding_eligible? || saved_change_to_status?
      return unless embedding_relevant_change?
    end

    if Rails.env.development? && ENV["ASYNC_EMBEDDING"] != "true"
      GenerateProductEmbeddingJob.perform_now(id) rescue GenerateProductEmbeddingJob.perform_later(id)
    else
      GenerateProductEmbeddingJob.perform_later(id)
    end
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
end
