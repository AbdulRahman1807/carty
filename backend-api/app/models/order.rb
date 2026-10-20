class Order < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id
  belongs_to :user
  belongs_to :coupon, optional: true
  has_many :order_items, dependent: :destroy
  has_many :payments, dependent: :destroy
  has_one :coupon_redemption, dependent: :destroy
  has_many :order_fulfillment_events, dependent: :destroy
  has_many :order_returns, dependent: :destroy

  EXPIRES_AFTER = 30.minutes
  STATUSES = %w[
    pending
    confirmed
    processing
    shipped
    delivered
    cancelled
    return_requested
    return_approved
    return_rejected
    returned
    payment_requires_review
  ].freeze

  PAYMENT_STATUSES = %w[unpaid paid refunded partially_refunded].freeze

  ALLOWED_TRANSITIONS = {
    "pending" => %w[confirmed cancelled payment_requires_review],
    "confirmed" => %w[processing shipped cancelled payment_requires_review],
    "processing" => %w[shipped cancelled],
    "shipped" => %w[delivered],
    "delivered" => %w[return_requested],
    "return_requested" => %w[return_approved return_rejected],
    "return_approved" => %w[returned cancelled],
    "return_rejected" => %w[delivered],
    "returned" => [],
    "cancelled" => [],
    "payment_requires_review" => %w[confirmed processing cancelled]
  }.freeze

  validates :order_number, presence: true, uniqueness: true
  validates :status, inclusion: { in: STATUSES }
  validates :payment_status, inclusion: { in: PAYMENT_STATUSES }
  validates :total, numericality: { greater_than_or_equal_to: 0 }
  validates :discount, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :tracking_url, format: { with: URI::DEFAULT_PARSER.make_regexp(%w[http https]), message: "must be a valid URL" }, allow_blank: true

  scope :requires_review, -> { where(status: "payment_requires_review") }
  scope :processing, -> { where(status: "processing") }
  scope :shipped, -> { where(status: "shipped") }
  scope :delivered, -> { where(status: "delivered") }
  scope :cancelled, -> { where(status: "cancelled") }
  scope :returns, -> { where(status: %w[return_requested return_approved return_rejected returned]) }

  before_validation :set_defaults, on: :create
  before_validation :generate_order_number, on: :create
  after_create :record_initial_event
  after_save :recalculate_totals

  def valid_status_transition?(new_status)
    return true if status == new_status # Idempotent no-op
    ALLOWED_TRANSITIONS[status]&.include?(new_status)
  end

  def can_cancel?
    status.in?(%w[pending confirmed processing payment_requires_review])
  end

  def return_window
    days = organization&.effective_business_settings&.dig("return_window_days") || OrderReturn::RETURN_WINDOW.in_days.to_i
    days.to_i.days
  end

  def can_return?
    return false unless status == "delivered"
    delivery_time = delivered_at || updated_at
    delivery_time >= return_window.ago
  end

  def return_window_expired?
    return true unless status == "delivered"
    delivery_time = delivered_at || updated_at
    delivery_time < return_window.ago
  end

  def record_fulfillment_event!(event_type:, to_status:, from_status: nil, actor: nil, notes: nil, metadata: {})
    user_record = actor.is_a?(User) ? actor : nil
    event_metadata = (metadata || {}).dup
    event_metadata["actor_type"] = "system" if actor == :system

    order_fulfillment_events.create!(
      org_id: org_id,
      user: user_record,
      event_type: event_type,
      from_status: from_status || status,
      to_status: to_status,
      notes: notes,
      metadata: event_metadata
    )
  end

  def payment_requires_review?
    status == "payment_requires_review"
  end

  def expired?
    status == "pending" && expires_at.present? && Time.current > expires_at
  end

  # Releases inventory back to product variants and releases reserved coupon capacity strictly once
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

      coupon_redemption&.release!

      update_columns(inventory_released: true)
      true
    end
  end

  def confirm_coupon_redemption!
    coupon_redemption&.confirm!
  end

  def release_coupon_redemption!
    coupon_redemption&.release!
  end

  # Expires an unpaid pending order and releases its inventory and coupon reservation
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

  def recalculate_totals
    pricing = PricingService.calculate_order(self)
    self.subtotal = pricing[:subtotal]
    self.discount = pricing[:discount]
    self.shipping_fee = pricing[:shipping_fee]
    self.tax = pricing[:tax]
    self.total = pricing[:total]
    self.pricing_details = pricing[:pricing_details]

    update_columns(
      subtotal: subtotal,
      discount: discount,
      shipping_fee: shipping_fee,
      tax: tax,
      total: total,
      pricing_details: pricing_details
    )
  end

  private

  def set_defaults
    self.status ||= "pending"
    self.payment_status ||= "unpaid"
    self.expires_at ||= EXPIRES_AFTER.from_now
    self.inventory_released = false if inventory_released.nil?
    self.discount ||= 0.0
    self.pricing_details ||= {}
  end

  def generate_order_number
    self.order_number ||= "ORD-#{Time.current.to_i}-#{SecureRandom.hex(3).upcase}"
  end

  def record_initial_event
    record_fulfillment_event!(
      event_type: "status_change",
      from_status: nil,
      to_status: status,
      actor: user,
      metadata: { "order_number" => order_number, "total" => total.to_s }
    )
  rescue StandardError => e
    Rails.logger.warn("Failed to record initial fulfillment event: #{e.message}")
  end
end
