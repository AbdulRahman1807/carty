class Category < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id

  belongs_to :parent, class_name: "Category", optional: true
  has_many :children, class_name: "Category", foreign_key: :parent_id, dependent: :destroy
  has_one_attached :image
  has_many :products, dependent: :destroy

  attr_accessor :remove_image
  before_save :purge_image_if_requested
  after_commit :sync_products_embedding, on: :update

  validates :name, presence: true
  validate :parent_belongs_to_same_organization

  private

  def sync_products_embedding
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?
    return unless saved_change_to_name? || saved_change_to_parent_id?

    category_ids = self_and_descendant_ids
    Product.where(category_id: category_ids, status: "active").find_each do |prod|
      GenerateProductEmbeddingJob.perform_later(prod.id)
    end
  end

  def self_and_descendant_ids
    visited = Set.new([id])
    queue = [self]

    while (cat = queue.shift)
      cat.children.find_each do |child|
        if visited.add?(child.id)
          queue << child
        end
      end
    end

    visited.to_a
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
end