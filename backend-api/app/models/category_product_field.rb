# frozen_string_literal: true

# A field a category offers its products (and those of the categories under it), in its own order.
class CategoryProductField < ApplicationRecord
  belongs_to :category
  belongs_to :product_field

  validates :product_field_id, uniqueness: { scope: :category_id }
  validate :both_belong_to_one_store

  private

  def both_belong_to_one_store
    errors.add(:product_field, "must belong to the same organization") if category && product_field && category.org_id != product_field.org_id
  end
end
