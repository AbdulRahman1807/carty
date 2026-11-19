# app/models/cart_migration.rb
# frozen_string_literal: true

class CartMigration < ApplicationRecord
  belongs_to :cart
  belongs_to :user
  belongs_to :organization, foreign_key: :org_id, inverse_of: false

  validates :migration_id, presence: true, uniqueness: true
  validates :status, presence: true

  STATUSES = %w[completed partial failed].freeze
  validates :status, inclusion: { in: STATUSES }

  def completed?
    status == "completed" || status == "partial"
  end
end
