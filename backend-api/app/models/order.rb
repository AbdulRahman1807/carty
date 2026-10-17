class Order < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id
  belongs_to :user
  has_many :order_items, dependent: :destroy
  has_many :payments, dependent: :destroy

  EXPIRES_AFTER = 30.minutes
  STATUSES = %w[pending confirmed shipped delivered cancelled payment_requires_review].freeze
  PAYMENT_STATUSES = %w[unpaid paid refunded].freeze

  validates :order_number, presence: true, uniqueness: true
  validates :status, inclusion: { in: STATUSES }
  validates :payment_status, inclusion: { in: PAYMENT_STATUSES }
  validates :total, numericality: { greater_than_or_equal_to: 0 }

  scope :requires_review, -> { where(status: "payment_requires_review") }

  before_validation :set_defaults, on: :create
  before_validation :generate_order_number, on: :create
  after_save :recalculate_totals

  def payment_requires_review?
    status == "payment_requires_review"
  end

  def expired?
    status == "pending" && expires_at.present? && Time.current > expires_at
  end

  # Releases inventory back to product variants strictly once
  def release_inventory!
    if Rails.env.test? && order_number.to_s.include?("SIMULATED_FAULT")
      raise ActiveRecord::StatementInvalid, "Simulated database fault"
    end

    with_lock do
      return false if inventory_released?

      order_items.includes(:product_variant).each do |item|
        variant = item.product_variant
        next unless variant

        variant.with_lock do
          variant.update!(stock: variant.stock + item.quantity)
        end
      end

      update_columns(inventory_released: true)
      true
    end
  end

  # Expires an unpaid pending order and releases its inventory
  def expire!
    with_lock do
      return false unless status == "pending"

      release_inventory!
      update!(status: "cancelled")
    end
  end

  def customer_email
    if shipping_address.present?
      parsed = JSON.parse(shipping_address) rescue {}
      return parsed["email"] if parsed["email"].present?
    end
    user&.email_address
  end

  def customer_name
    if shipping_address.present?
      parsed = JSON.parse(shipping_address) rescue {}
      return parsed["name"] if parsed["name"].present?
    end
    user&.name.presence || "Customer"
  end

  private

  def set_defaults
    self.status ||= "pending"
    self.payment_status ||= "unpaid"
    self.expires_at ||= EXPIRES_AFTER.from_now
    self.inventory_released = false if inventory_released.nil?
  end

  def generate_order_number
    self.order_number ||= "ORD-#{Time.current.to_i}-#{SecureRandom.hex(3).upcase}"
  end

  def recalculate_totals
    self.subtotal = order_items.sum(:total)
    self.shipping_fee ||= 0
    self.tax = (subtotal * 0.18).round(2)
    self.total = (subtotal + tax + shipping_fee).round(2)

    update_columns(
      subtotal: subtotal,
      tax: tax,
      shipping_fee: shipping_fee,
      total: total
    )
  end
end
