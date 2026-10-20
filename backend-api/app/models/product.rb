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

  accepts_nested_attributes_for :variants, allow_destroy: true,reject_if: :all_blank
  accepts_nested_attributes_for :product_attributes, allow_destroy: true,reject_if: :all_blank

  validates :name, presence: true
  validates :org_id, presence: true
  validates :category_id, presence: true
  validates :status, inclusion: { in: %w[active inactive archived], message: "%{value} is not a valid status" }

  attr_accessor :remove_image
  before_save :purge_images_if_requested

  validate :must_have_at_least_one_variant
  validate :category_belongs_to_same_organization

  private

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
