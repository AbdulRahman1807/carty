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

