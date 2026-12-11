class Order < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id, inverse_of: :orders
  belongs_to :user
  belongs_to :coupon, optional: true
  has_many :order_items, dependent: :destroy
  has_many :payments, dependent: :destroy
  has_many :refund_operations, through: :payments
  has_one :coupon_redemption, dependent: :destroy
  has_many :order_fulfillment_events, dependent: :destroy
  has_many :order_returns, dependent: :destroy
  has_many :credit_notes, dependent: :restrict_with_exception
  has_many :reviews, dependent: :nullify

  before_validation :set_defaults, on: :create
  before_validation :generate_order_number, on: :create
  before_save :assign_invoice_number, if: :invoice_due?
  around_save :track_initial_order_creation, prepend: true
  before_create :set_guest_token_if_needed
  after_create :record_initial_event
  around_destroy :track_destroying_order, prepend: true

  attr_accessor :raw_guest_token, :expected_total

  # A guest's way back to their order from another browser or device (OrdersController#lookup):
  # a signed token for this one order that expires, and stops working once the order's guest
  # access is removed (anonymize_customer_pii! clears the digest it's tied to).
  GUEST_LOOKUP_TTL = 1.day
  generates_token_for :guest_lookup, expires_in: GUEST_LOOKUP_TTL do
    guest_token_digest
  end

  # The emailed link to review what was delivered (ReviewRequestJob, OrderReviewsController): signed,
  # for this one order, and expiring. It only lets someone review the order's products; it doesn't
  # open the order (valid_guest_token? doesn't accept it). It stops working once the order's
  # personal data is erased, which changes what it is tied to.
  REVIEW_REQUEST_TTL = 30.days
  generates_token_for :review_request, expires_in: REVIEW_REQUEST_TTL do
    Digest::SHA256.hexdigest(shipping_address.to_s)
  end

  EXPIRES_AFTER = 30.minutes
  EXPIRY_NOTE = "Not paid in time; the reserved items were released"
  # An order the store team creates for a customer waits this long for the customer to pay
  # from the emailed link, holding its stock, before it expires like an abandoned checkout.
  PAYMENT_REQUEST_VALID_FOR = 3.days
  # Anti-hoarding limits: unpaid orders reserve stock until they expire.
  MAX_QUANTITY_PER_LINE = ENV.fetch("CHECKOUT_MAX_QUANTITY_PER_LINE", 25).to_i
  MAX_OPEN_UNPAID_ORDERS_PER_USER = ENV.fetch("CHECKOUT_MAX_OPEN_UNPAID_ORDERS", 3).to_i

  scope :open_unpaid, -> { where(status: "pending", payment_status: "unpaid", inventory_released: false).where("expires_at > ?", Time.current) }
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

  # How the customer pays: online through Razorpay before the order is confirmed, or in cash to
  # the courier on delivery (CashOnDelivery). A cash-on-delivery order is confirmed when it is
  # placed and becomes paid when it is delivered.
  PAYMENT_METHODS = %w[online cash_on_delivery].freeze

  # The order lifecycle (AASM state machine on the status column). Status changes go through
  # these events, never by writing status: each event knows which statuses it may start from,
  # and every transition is recorded on the order's timeline (OrderFulfillmentEvent) with who
  # made it. Services own the rest of each step (locking, stock, refunds, emails).
  #
  # Call an event with one options hash: order.ship!(actor: user, notes: "...", metadata: {...}).
  # actor is a User, or :system for gateway and scheduled changes.
  #
  #   pending ──confirm──▶ confirmed ──start_processing──▶ processing ──ship──▶ shipped ──deliver──▶ delivered
  #      │                    │  └──────────────ship────────────────────────────▲                       │
  #      └──────cancel────────┴──────────cancel─────────▶ cancelled              request_return ◀──────┘
  #   delivered ──request_return──▶ return_requested ──approve_return──▶ return_approved ──complete_return──▶ returned
  #                                       └──reject_return──▶ delivered        (partial return) └──────────▶ delivered
  #   any other status ──flag_for_review──▶ payment_requires_review ──resolve_review(to)──▶ confirmed|processing|shipped|delivered
  #                                                                  └──cancel──▶ cancelled
  #   shipped ──return_to_origin──▶ cancelled   (the courier couldn't deliver and brought it back: "RTO")
  #
  # "return_rejected" is kept for orders saved before rejected returns went straight back to
  # "delivered"; nothing enters it any more.
  include AASM
  include StatusLifecycle

  aasm column: :status, whiny_transitions: true, whiny_persistence: true, create_scopes: false do
    state :pending, initial: true
    (STATUSES - ["pending"]).each { |name| state name.to_sym }

    # Payment captured (PaymentConfirmation).
    event :confirm do
      transitions from: :pending, to: :confirmed
    end

    event :start_processing do
      transitions from: :confirmed, to: :processing
    end

    event :ship do
      before { self.shipped_at = Time.current }
      transitions from: %i[confirmed processing], to: :shipped
    end

    event :deliver do
      before { self.delivered_at = Time.current }
      transitions from: :shipped, to: :delivered
    end

    # The courier couldn't deliver (refused, unreachable, wrong address) and returned the parcel
    # to the store: the order ends cancelled (OrderFulfillmentService.return_to_origin!).
    event :return_to_origin do
      before { self.cancelled_at ||= Time.current }
      transitions from: :shipped, to: :cancelled
    end

    # By the customer or the team before shipment (OrderCancellationService), or by the expiry
    # job for an unpaid order (Order#expire!).
    event :cancel do
      before { self.cancelled_at ||= Time.current }
      transitions from: %i[pending confirmed processing payment_requires_review], to: :cancelled
    end

    event :request_return do
      transitions from: :delivered, to: :return_requested
    end

    event :approve_return do
      transitions from: :return_requested, to: :return_approved
    end

    event :reject_return do
      transitions from: %i[return_requested return_rejected], to: :delivered
    end

    # The returned items arrived: the whole order came back, or part of it (still delivered).
    event :complete_return do
      transitions from: :return_approved, to: :returned, guard: :all_items_returned?
      transitions from: :return_approved, to: :delivered
    end

    # Payment or refund reconciliation found something the owner must check (late capture,
    # amount mismatch, refund discrepancy). See #flag_payment_review!.
    event :flag_for_review do
      transitions from: (STATUSES - ["payment_requires_review"]).map(&:to_sym), to: :payment_requires_review
    end

    # The owner resolves a review to the status the order should be in:
    # order.resolve_review!(:shipped, actor: owner).
    event :resolve_review do
      transitions from: :payment_requires_review, to: %i[confirmed processing shipped delivered]
    end

    after_all_events :record_transition_event
  end

  # Timeline entry type for each event (OrderFulfillmentEvent::EVENT_TYPES).
  EVENT_TIMELINE_TYPES = {
    confirm: "status_change",
    start_processing: "processing",
    ship: "shipped",
    deliver: "delivered",
    return_to_origin: "returned_to_origin",
    cancel: "cancelled",
    request_return: "return_requested",
    approve_return: "return_approved",
    reject_return: "return_rejected",
    complete_return: "returned",
    flag_for_review: "status_change",
    resolve_review: "payment_review_resolved",
  }.freeze

  # The order's payment, a second state machine on payment_status. It follows the order's
  # Razorpay payments: paid when one is captured (PaymentConfirmation), then partly or fully
  # refunded as refunds are processed (RefundService). An over-refund leaves it "partially
  # refunded" and flags the order for review, so a refunded order can step back to partial.
  aasm :payment, column: :payment_status, whiny_transitions: true, whiny_persistence: true, create_scopes: false do
    state :unpaid, initial: true
    state :paid, :partially_refunded, :refunded

    event :receive_payment do
      transitions from: %i[unpaid paid], to: :paid
    end

    # order.record_refund!(:refunded) / order.record_refund!(:partially_refunded)
    event :record_refund do
      transitions from: %i[paid partially_refunded refunded], to: %i[partially_refunded refunded]
    end
  end

  # Every status change the order lifecycle allows, as { from => [to, ...] } (StatusLifecycle).
  ALLOWED_TRANSITIONS = allowed_transitions

  # The events the store team fires from the order screen's status buttons; payments, returns
  # and reviews have their own workflows.
  TEAM_EVENTS = %i[start_processing ship deliver cancel].freeze

  # The statuses the store team can move this order to from the order screen. An order under
  # payment review is resolved (by the owner) to where it should be, or cancelled.
  def team_next_statuses
    # An order flagged after it shipped can't be cancelled (OrderCancellationService).
    return self.class.statuses_reached_by(:resolve_review) + (shipped_at ? [] : ["cancelled"]) if payment_requires_review?

    TEAM_EVENTS.select { |event| aasm.may_fire_event?(event) }.flat_map { |event| self.class.statuses_reached_by(event) }.uniq
  end

  validates :order_number, presence: true, uniqueness: true
  validates :status, inclusion: { in: STATUSES }
  validates :payment_status, inclusion: { in: PAYMENT_STATUSES }
  validates :payment_method, inclusion: { in: PAYMENT_METHODS }
  validates :total, numericality: { greater_than_or_equal_to: 0 }
  validates :subtotal, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :tax, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :shipping_fee, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :discount, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :tracking_url, format: { with: URI::DEFAULT_PARSER.make_regexp(%w[http https]), message: "must be a valid URL" }, allow_blank: true
  validate :prevent_financial_mutation_when_locked, on: :update

  scope :requires_review, -> { where(status: "payment_requires_review") }
  scope :processing, -> { where(status: "processing") }
  scope :shipped, -> { where(status: "shipped") }
  scope :delivered, -> { where(status: "delivered") }
  scope :cancelled, -> { where(status: "cancelled") }
  scope :returns, -> { where(status: %w[return_requested return_approved return_rejected returned]) }


  def valid_status_transition?(new_status)
    return true if status == new_status # Idempotent no-op
    ALLOWED_TRANSITIONS[status]&.include?(new_status)
  end

  def can_cancel?
    may_cancel?
  end

  # The seller on this order's tax invoice: as saved when it was issued, or the store's current
  # details for an invoice issued before they were saved.
  def invoice_seller_details
    invoice_seller.presence || InvoiceSeller.details_for(organization)
  end

  def cash_on_delivery?
    payment_method == "cash_on_delivery"
  end

  # What the courier collects at the door: the total, until the cash is recorded on delivery.
  def amount_due_on_delivery
    cash_on_delivery? && unpaid? && !cancelled? ? total : BigDecimal("0")
  end

  # The return window promised when the order was placed (saved on it then); an order placed
  # before it was saved follows the store's current setting.
  def return_window
    (return_window_days || store_return_window_days).days
  end

  def can_return?
    return false unless status == "delivered"
    delivery_time = delivered_at || updated_at
    delivery_time >= return_window.ago
  end

  # The last moment a return can be requested: the return window after delivery.
  def return_deadline
    return nil unless delivered_at || %w[delivered return_requested return_approved return_rejected returned].include?(status)

    (delivered_at || updated_at) + return_window
  end

  # What the customer may still send back: per order item, the units not already in a return.
  # Empty unless the order is delivered and inside its return window.
  def return_options
    items = can_return? ? OrderReturnService.returnable_quantities(order_items).map { |id, quantity| { order_item_id: id, returnable_quantity: quantity } } : []
    returnable = items.select { |item| item[:returnable_quantity].positive? }
    { eligible: returnable.any?, deadline: return_deadline, items: returnable }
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

  # Flags the order for the owner to check (the flag_for_review event), recording why. An order
  # already under review stays so, and the new reason is added to its timeline as a note.
  def flag_payment_review!(reason:, notes: nil, actor: :system, metadata: {})
    metadata = { "review_reason" => reason }.merge(metadata.to_h.transform_keys(&:to_s))
    if payment_requires_review?
      record_fulfillment_event!(event_type: "note_added", to_status: status, actor: actor, notes: notes || reason, metadata: metadata)
      return false
    end

    flag_for_review!(actor: actor, notes: notes || reason, metadata: metadata)
  end

  def expired?
    status == "pending" && expires_at.present? && Time.current > expires_at
  end

  # Which time this order was flagged for payment review: the id of the timeline entry that
  # flagged it (a note added while it was already under review doesn't count). Review alerts are
  # keyed on it, so each flag sends its own and the same flag never sends twice.
  def payment_review_flag_id
    order_fulfillment_events.where(to_status: "payment_requires_review")
                            .where.not(from_status: "payment_requires_review").maximum(:id)
  end

  # The customer has paid and the bank hasn't confirmed it yet: the order isn't paid, but it
  # mustn't be paid again (Payment#awaiting_capture?).
  def payment_awaiting_capture?
    payment_status == "unpaid" && payments.any?(&:awaiting_capture?)
  end

  # Releases inventory back to product variants and releases reserved coupon capacity strictly once
  def release_inventory!
    if Rails.env.test? && order_number.to_s.include?("SIMULATED_FAULT")
      raise ActiveRecord::StatementInvalid, "Simulated database fault"
    end

    with_lock do
      return false if inventory_released?

      ProductVariant.restock!(order_items.group(:product_variant_id).sum(:quantity))

      coupon_redemption&.release!

      update_columns(inventory_released: true) # rubocop:disable Rails/SkipsModelValidations -- a flag on an order whose financial terms are locked
      true
    end
  end

  # Raised when an order paid after it expired can't take back its stock or coupon.
  class ReclaimError < StandardError; end

  # Takes back the stock and coupon use an order released when it expired, for a late payment
  # the owner accepts (OrdersController#resolve_payment_review!). Variants are locked in id order,
  # the order checkout locks them in. Raises ReclaimError, changing nothing, when a unit has sold
  # since or the coupon's limit is used up; run it inside the caller's transaction.
  def reclaim_released_inventory!
    with_lock do
      return false unless inventory_released?

      items = order_items.select(&:product_variant_id)
      variants = ProductVariant.where(id: items.map(&:product_variant_id).uniq).order(:id).lock.index_by(&:id)
      needed = items.group_by(&:product_variant_id).transform_values { |lines| lines.sum(&:quantity) }
      needed.each do |variant_id, quantity|
        variant = variants.fetch(variant_id)
        next if variant.stock >= quantity

        raise ReclaimError, "Only #{variant.stock} of #{variant.product&.name || 'an item'} left, and this order needs #{quantity}. Cancel the order to refund the customer, or restock first."
      end
      needed.each { |variant_id, quantity| variants[variant_id].update!(stock: variants[variant_id].stock - quantity) }

      if coupon_redemption&.released? && !coupon_redemption.reinstate!
        raise ReclaimError, "Coupon #{coupon_redemption.coupon.code} has reached its limit since this order expired. Cancel the order to refund the customer."
      end

      update_columns(inventory_released: false) # rubocop:disable Rails/SkipsModelValidations -- a flag on an order whose financial terms are locked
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
      return false unless pending?

      release_inventory!
      self.cancellation_reason = EXPIRY_NOTE
      cancel!(actor: :system, notes: EXPIRY_NOTE, metadata: { "reason" => "payment_expired" })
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
      name = parsed["full_name"].presence || parsed["name"].presence
      return name if name.present?
    end
    user&.name.presence || "Customer"
  end

  def self.anonymize_address_snapshot(raw_address)
    return "{}" if raw_address.blank?

    parsed = if raw_address.is_a?(Hash)
      raw_address.with_indifferent_access
    else
      begin
        JSON.parse(raw_address).with_indifferent_access
      rescue StandardError
        {}
      end
    end

    if parsed.blank?
      # Fallback for plain-text non-JSON addresses to prevent unparseable empty structures
      return { "full_name" => "Deleted Customer", "address" => "[REDACTED]" }.to_json
    end

    anonymized = {
      "full_name" => "Deleted Customer",
      "address" => "[REDACTED]",
      "city" => (parsed[:city] || parsed[:town]).presence,
      "state" => (parsed[:state] || parsed[:province] || parsed[:region]).presence,
      "zip_code" => (parsed[:zip_code] || parsed[:postal_code] || parsed[:pincode] || parsed[:pin]).presence,
      "country" => (parsed[:country] || parsed[:country_code] || "IN").presence,
    }.compact

    anonymized.to_json
  end

  def anonymize_customer_pii!
    attrs_to_update = {}
    if shipping_address.present?
      attrs_to_update[:shipping_address] = self.class.anonymize_address_snapshot(shipping_address)
    end
    if billing_address.present?
      attrs_to_update[:billing_address] = self.class.anonymize_address_snapshot(billing_address)
    end
    attrs_to_update[:guest_token_digest] = nil if guest_token_digest.present?
    if cancelled? && cancellation_reason.present? && cancellation_reason != "Cancelled by customer"
      attrs_to_update[:cancellation_reason] = "Cancelled by customer"
    end

    update_columns(attrs_to_update) if attrs_to_update.any? # rubocop:disable Rails/SkipsModelValidations -- anonymising an order whose financial terms are locked

    payments.find_each do |payment|
      payment.anonymize_customer_pii! if payment.respond_to?(:anonymize_customer_pii!)
    end

    # A guest's review has no account to remove it with, so it goes with the order's personal data
    # (an account's reviews are destroyed with the account).
    reviews.where(user_id: nil).find_each(&:destroy)

    NotificationDelivery.where(record_type: "Order", record_id: id).find_each do |nd|
      nd.update_columns(recipient: "anonymized@deleted.local") # rubocop:disable Rails/SkipsModelValidations -- anonymising delivery records
    end

    order_returns.find_each do |ret|
      ret.update_columns(reason: "Return requested by customer", admin_notes: "[REDACTED]") # rubocop:disable Rails/SkipsModelValidations -- anonymising return records
    end
  end

  def self.destroying_order?(order_id)
    Thread.current[:destroying_order_ids]&.include?(order_id)
  end

  def initial_order_creation?
    @initial_order_creation == true
  end

  def checkout_terms_established?
    return false unless persisted?

    pd = parsed_pricing_details(pricing_details)
    pd.present? && !pd.empty?
  end

  def checkout_terms_established_was?
    return false unless persisted?

    pd = parsed_pricing_details(pricing_details_was)
    pd.present? && !pd.empty?
  end

  def financial_locked?
    checkout_terms_established? || (
      persisted? && (
        payment_status.in?(%w[paid refunded partially_refunded]) ||
        status.in?(%w[confirmed processing shipped delivered cancelled returned return_requested return_approved return_rejected payment_requires_review])
      )
    )
  end

  def financial_locked_was?
    return false unless persisted?

    checkout_terms_established_was? || (
      payment_status_was.in?(%w[paid refunded partially_refunded]) ||
      status_was.in?(%w[confirmed processing shipped delivered cancelled returned return_requested return_approved return_rejected payment_requires_review])
    )
  end

  def parsed_pricing_details(val)
    if val.is_a?(String)
      JSON.parse(val) rescue {}
    elsif val.is_a?(Hash)
      val
    else
      {}
    end
  end

  def recalculate_totals
    return false if financial_locked?

    pricing = PricingService.calculate_order(self)
    self.subtotal = pricing[:subtotal]
    self.discount = pricing[:discount]
    self.shipping_fee = pricing[:shipping_fee]
    self.tax = pricing[:tax]
    self.total = pricing[:total]
    self.pricing_details = pricing[:pricing_details]

    update_columns( # rubocop:disable Rails/SkipsModelValidations -- totals of an unlocked order, recalculated in place
      subtotal: subtotal,
      discount: discount,
      shipping_fee: shipping_fee,
      tax: tax,
      total: total,
      pricing_details: pricing_details
    )
  end

  def guest?
    guest_token_digest.present? || user&.guest?
  end

  def generate_guest_token
    token = SecureRandom.hex(32)
    self.raw_guest_token = token
    self.guest_token_digest = Digest::SHA256.hexdigest(token)
    token
  end

  # The token handed out when the guest order was placed, or one from an order lookup.
  def valid_guest_token?(token)
    return false if guest_token_digest.blank? || token.blank?

    token = token.to_s.strip
    ActiveSupport::SecurityUtils.secure_compare(guest_token_digest, Digest::SHA256.hexdigest(token)) ||
      self.class.find_by_token_for(:guest_lookup, token)&.id == id
  end

  # Whether contact is the email or phone number this order was placed with: email ignoring
  # case, phone by its last 10 digits (so +91 and spaces don't matter).
  def placed_with_contact?(contact)
    value = contact.to_s.strip
    return false if value.blank?

    address = (JSON.parse(shipping_address.to_s) rescue {}).to_h
    if value.include?("@")
      address["email"].to_s.strip.casecmp?(value)
    else
      digits = value.gsub(/\D/, "").last(10)
      digits.length == 10 && address["phone"].to_s.gsub(/\D/, "").last(10) == digits
    end
  end

  private

  def track_destroying_order
    (Thread.current[:destroying_order_ids] ||= Set.new) << id
    yield
  ensure
    Thread.current[:destroying_order_ids]&.delete(id)
  end

  def track_initial_order_creation
    was_new = new_record?
    @initial_order_creation = true if was_new
    yield
  ensure
    @initial_order_creation = false
  end

  # The GST tax invoice is issued once: when an online payment is received, or, for cash on
  # delivery, when the goods are shipped (GST requires the invoice by the time the goods leave).
  def invoice_due?
    return false if invoice_number.present?

    will_save_change_to_payment_status?(to: "paid") || (cash_on_delivery? && will_save_change_to_status?(to: "shipped"))
  end

  def assign_invoice_number
    return unless organization

    self.invoiced_at = Time.current
    self.invoice_number = InvoiceSequence.next_number!(organization, at: invoiced_at)
    self.invoice_seller = InvoiceSeller.details_for(organization)
  end


  def prevent_financial_mutation_when_locked
    return unless financial_locked_was? || transitioning_to_locked_state?

    financial_attrs = %w[subtotal discount shipping_fee tax total pricing_details coupon_id coupon_code]
    decimal_attrs = %w[subtotal discount shipping_fee tax total]
    integer_attrs = %w[coupon_id]

    mutated = financial_attrs.select do |attr|
      if attribute_changed?(attr)
        old_val = attribute_was(attr)
        new_val = public_send(attr)
        if old_val.nil? && new_val.nil?
          false
        elsif decimal_attrs.include?(attr)
          old_val.to_d != new_val.to_d
        elsif integer_attrs.include?(attr)
          old_val.to_i != new_val.to_i
        elsif attr == "pricing_details"
          old_h = old_val.is_a?(String) ? (JSON.parse(old_val) rescue old_val) : old_val
          new_h = new_val.is_a?(String) ? (JSON.parse(new_val) rescue new_val) : new_val
          old_h != new_h
        else
          old_val.to_s != new_val.to_s
        end
      else
        false
      end
    end

    if mutated.any?
      errors.add(:base, "Financial terms are immutable for locked order (attempted to modify: #{mutated.join(', ')})")
    end
  end

  def transitioning_to_locked_state?
    (status_changed? && status.in?(%w[confirmed processing shipped delivered cancelled returned return_requested return_approved return_rejected payment_requires_review])) ||
      (payment_status_changed? && payment_status.in?(%w[paid refunded partially_refunded]))
  end

  def set_guest_token_if_needed
    if user&.guest? && guest_token_digest.blank?
      generate_guest_token
    end
  end

  def set_defaults
    self.status ||= "pending"
    self.payment_status ||= "unpaid"
    self.payment_method ||= "online"
    # Only an online order waits for its payment; a cash-on-delivery order holds its stock until
    # it is delivered or cancelled.
    self.expires_at ||= EXPIRES_AFTER.from_now unless cash_on_delivery?
    self.inventory_released = false if inventory_released.nil?
    self.discount ||= 0.0
    self.pricing_details ||= {}
    self.return_window_days ||= store_return_window_days
  end

  def store_return_window_days
    (organization&.effective_business_settings&.dig("return_window_days") || OrderReturn::RETURN_WINDOW.in_days).to_i
  end

  def generate_order_number
    self.order_number ||= "ORD-#{Time.current.to_i}-#{SecureRandom.hex(3).upcase}"
  end

  # Guard for complete_return: every unit of the order has come back in completed returns.
  def all_items_returned?
    returned = OrderReturnItem.joins(:order_return).where(order_returns: { order_id: id, status: "completed" }).sum(:quantity)
    returned >= order_items.sum(:quantity)
  end

  # after_all_events: one timeline entry per status change, saying who made it. Only the
  # persisting (bang) events change the stored status, so only they are recorded.
  def record_transition_event(*args)
    event_name = aasm.current_event.to_s
    return unless event_name.end_with?("!")

    options = args.last.is_a?(Hash) ? args.last : {}
    record_fulfillment_event!(
      event_type: EVENT_TIMELINE_TYPES.fetch(event_name.delete_suffix("!").to_sym),
      from_status: aasm.from_state.to_s,
      to_status: aasm.current_state.to_s, # the state reached (to_state lists every target of a multi-target event)
      actor: options[:actor],
      notes: options[:notes],
      metadata: (options[:metadata] || {}).to_h.transform_keys(&:to_s)
    )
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
    Rails.error.report(e, handled: true, context: { order_id: id })
  end
end
