class Category < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id

  belongs_to :parent, class_name: "Category", optional: true
  has_many :children, class_name: "Category", foreign_key: :parent_id, dependent: :destroy
  has_one_attached :image
  has_many :products, dependent: :destroy

  attr_accessor :remove_image
  before_save :purge_image_if_requested
  
  validates :name, presence: true
  validate :parent_belongs_to_same_organization

  private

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