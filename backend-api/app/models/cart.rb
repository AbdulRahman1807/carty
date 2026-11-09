# app/models/cart.rb
# frozen_string_literal: true

class Cart < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id
  belongs_to :user
  has_many :cart_items, dependent: :destroy
  has_many :cart_migrations, dependent: :destroy

  before_validation :set_org_id_from_user, on: :create, if: -> { org_id.blank? && user.present? }

  validates :org_id, presence: true
  validates :user_id, presence: true, uniqueness: {
    scope: :org_id,
    message: "already has a cart for this organization"
  }
  validate :user_matches_organization

  def subtotal
    cart_items.sum(:total)
  end

  def clear!
    cart_items.destroy_all
  end

  # Removes what a paid order bought: each ordered variant's quantity comes off the matching
  # cart line (the line is deleted when nothing is left). Items added to the cart after
  # checkout started are untouched.
  def remove_purchased!(order)
    order.order_items.each do |order_item|
      line = cart_items.find_by(product_variant_id: order_item.product_variant_id)
      next unless line

      remaining = line.quantity.to_i - order_item.quantity.to_i
      remaining.positive? ? line.update!(quantity: remaining) : line.destroy!
    end
  end

  private

  def set_org_id_from_user
    self.org_id = user.org_id
  end

  def user_matches_organization
    return unless user.present? && org_id.present?

    if user.org_id != org_id
      errors.add(:org_id, "must match user organization")
    end
  end
end

