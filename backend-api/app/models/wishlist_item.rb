# frozen_string_literal: true

# A product a customer has saved for later. One row per customer and product.
class WishlistItem < ApplicationRecord
  belongs_to :user
  belongs_to :product

  validates :product_id, uniqueness: { scope: :user_id }
end
