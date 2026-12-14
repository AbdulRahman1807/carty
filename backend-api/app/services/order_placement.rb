# frozen_string_literal: true

# Places an order: the checks every order must pass, then, in one transaction, stock reserved
# (rows locked in id order), the order priced by PricingService and saved, and a coupon
# reserved. Used by storefront checkout (OrdersController#create) and by the store team
# creating an order for a customer (Admin::OrdersController#create), so both follow the same
# rules.
#
# The order's payment_method says how it is paid. An online order is paid afterwards through
# Razorpay and expires if it isn't. A cash-on-delivery order (CashOnDelivery) is confirmed in
# the same transaction it is placed in: its coupon is used, the purchased items leave the
# customer's cart and the confirmation emails go out, as for a paid online order.
#
# The caller builds the order (customer, store, and how long it is held unpaid) and resolves
# the delivery address. Problems are added to order.errors; the result says how to answer.
class OrderPlacement
  Result = Struct.new(:order, :status, keyword_init: true) do
    def placed? = order.persisted?
  end

  # items: [{ product_id:, product_variant_id:, quantity: }]
  # shipping_address: Hash with string keys (see Address#to_order_snapshot).
  # require_contact_email: true when the customer has no account email (guest checkout), so
  #   the confirmation and tax invoice need the address's email.
  # expected_total: the total the customer was shown; the order is refused if it differs.
  # placed_by_store_team: the team is placing it for the customer (messages say "this customer").
  # actor: who placed it, for the order timeline (the customer, or the team member).
  def self.call(order:, items:, shipping_address:, coupon_code: nil, expected_total: nil, require_contact_email: false, placed_by_store_team: false, actor: nil)
    new(order, items, shipping_address, coupon_code, expected_total, require_contact_email, placed_by_store_team, actor).call
  end

  def initialize(order, items, shipping_address, coupon_code, expected_total, require_contact_email, placed_by_store_team, actor)
    @placed_by_store_team = placed_by_store_team
    @actor = actor || order.user
    @order = order
    @items = items
    @shipping_address = shipping_address || {}
    @coupon_code = coupon_code
    @expected_total = expected_total
    @require_contact_email = require_contact_email
  end

  def call
    refusal = check_store || check_open_unpaid || check_payments || check_address
    return refusal if refusal

    @order.shipping_address = @shipping_address.to_json
    place!
    after_cash_on_delivery_placed if placed? && @order.cash_on_delivery?
    result
  end

  private

  def result(status = nil)
    Result.new(order: @order, status: status)
  end

  def placed?
    @order.persisted? && @order.errors.empty?
  end

  def refuse(message, status = nil)
    @order.errors.add(:base, message)
    result(status)
  end

  def check_store
    return unless GstCalculator.registration_status(@order.organization) == :missing

    Rails.logger.error("[OrderPlacement] refused: store #{@order.organization.slug} has no GST registration state (set business_settings.gst_state or legal.gstin, or mark the store gst_exempt)")
    refuse("This store can't accept orders yet because its GST registration isn't set up. Please try again later.")
  end

  def check_open_unpaid
    return if @order.user.guest?

    open_unpaid = Order.open_unpaid.where(user_id: @order.user_id, org_id: @order.org_id).count
    return if open_unpaid < Order::MAX_OPEN_UNPAID_ORDERS_PER_USER

    if @placed_by_store_team
      refuse("This customer has #{open_unpaid} unpaid orders awaiting payment. They need to pay for or cancel one before another can be created.", :too_many_requests)
    else
      refuse("You have #{open_unpaid} unpaid orders awaiting payment. Please complete or cancel them before placing a new order.", :too_many_requests)
    end
  end

  def check_payments
    unless Order::PAYMENT_METHODS.include?(@order.payment_method)
      return refuse("Choose how to pay: online or cash on delivery")
    end
    # Cash on delivery needs the order's total, so it is checked once the order is priced.
    return if @order.cash_on_delivery?

    gateway = RazorpayGateway.for_store(@order.organization)
    return if gateway&.configured?

    Rails.logger.error("[OrderPlacement] refused: Razorpay keys are not set (RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET)")
    refuse("This store can't accept payments right now. Please try again later.")
  end

  def check_address
    addr = @shipping_address
    country = addr["country"].to_s.strip.upcase.presence || "IN"
    meta = AddressMetadata.for_country(country)
    postal = addr["zip_code"].presence || addr["postal_code"].presence
    if addr.blank? || addr["address"].blank? || (meta[:postal_required] && postal.blank?)
      return refuse("Delivery address with street address and zip code is required to place an order")
    end
    # The state decides how GST is split (CGST and SGST, or IGST), so it can't be left out.
    if addr["city"].blank? || (meta[:subdivision_required] && addr["state"].blank?)
      return refuse("Delivery address needs a city and #{(meta[:subdivision_label] || 'state').downcase}")
    end

    errors = ShippingAddressValidation.errors(addr)
    if errors.any?
      errors.each { |message| @order.errors.add(:base, message) }
      return result
    end

    # Without an account email, the confirmation and tax invoice would go nowhere. (Its
    # format is checked above.)
    if @require_contact_email && addr["email"].to_s.strip.blank?
      return refuse("Please enter your email address so we can send your order confirmation and invoice")
    end

    serviceability = ShippingCalculator.serviceability(addr, @order.organization)
    refuse(serviceability[:error_message] || "Delivery is not available to this address") unless serviceability[:serviceable]
  end

  def place!
    ActiveRecord::Base.transaction do
      if @items.blank?
        @order.errors.add(:base, "Items required")
        raise ActiveRecord::Rollback
      end

      lock_customer_orders!
      raise ActiveRecord::Rollback if check_open_unpaid

      items_payload = reserve_items!
      coupon = lock_coupon!
      pricing = price!(items_payload, coupon)
      apply_pricing!(pricing, coupon)

      raise ActiveRecord::Rollback unless @order.save

      if coupon.present? && pricing[:discount] > 0
        @order.create_coupon_redemption!(coupon: coupon, user: @order.user, discount_amount: pricing[:discount], status: "reserved")
      end

      confirm_cash_on_delivery! if @order.cash_on_delivery?
    end
  end

  # Nothing to wait for: the order is confirmed and its coupon used, as payment would.
  def confirm_cash_on_delivery!
    @order.confirm!(actor: @actor, notes: "Cash on delivery: #{Inr.format(@order.total)} to be collected by the courier",
                    metadata: { "payment_method" => "cash_on_delivery" })
    @order.confirm_coupon_redemption!
  end

  # After the order commits: the purchased items leave the cart and the confirmation emails
  # go out (a store-placed order still emails the customer and the team).
  def after_cash_on_delivery_placed
    PaymentConfirmation.remove_purchased_from_cart(@order)
    Notifications.deliver_later("order_confirmation", @order)
    Notifications.deliver_later("staff_new_order", @order)
  end

  def value(item, key)
    item[key] || item[key.to_s]
  end

  # Takes each line's quantity out of stock and adds the line to the order.
  # Held until the transaction ends, so this customer's orders are placed one at a time.
  def lock_customer_orders!
    return if @order.user.guest?

    ActiveRecord::Base.connection.execute(
      ActiveRecord::Base.sanitize_sql([ "SELECT pg_advisory_xact_lock(hashtext(?))", "orders:customer:#{@order.user_id}" ])
    )
  end

  def reserve_items!
    # Lock every stock row this order can touch up front, in ascending id order. Locking
    # them one by one in the order the request lists them lets two concurrent orders for the
    # same items (listed differently) each hold one row and wait for the other: a deadlock.
    # The per-item lock! calls below then re-lock rows this transaction already holds.
    explicit_variant_ids = @items.filter_map { |i| value(i, :product_variant_id).to_i }.select(&:positive?)
    implicit_product_ids = @items.reject { |i| value(i, :product_variant_id).to_i.positive? }
                                 .filter_map { |i| value(i, :product_id).to_i }.select(&:positive?)
    ProductVariant.where(id: explicit_variant_ids).or(ProductVariant.where(product_id: implicit_product_ids))
                  .order(:id).lock.pluck(:id)

    ordered_units = Hash.new(0)
    @items.map do |item|
      product = Product.find_by(id: value(item, :product_id))
      rollback!("Product not found") unless product
      rollback!("#{product.name} is no longer available for purchase") unless product.status == "active"
      rollback!("All items must belong to the same store") if product.org_id != @order.org_id

      variant_id = value(item, :product_variant_id)
      variant = if variant_id.present? && variant_id.to_i > 0
                  product.variants.find_by(id: variant_id)
      elsif product.variants.count == 1
                  product.variants.first
      end
      rollback!("Variant not found") unless variant
      rollback!("#{variant.name.presence || product.name} is no longer available for purchase") unless variant.is_active?

      qty = value(item, :quantity).to_i
      rollback!("Invalid quantity") if qty < 1
      ordered_units[variant.id] += qty
      rollback!("You can order at most #{Order::MAX_QUANTITY_PER_LINE} units of #{product.name} per order") if ordered_units[variant.id] > Order::MAX_QUANTITY_PER_LINE

      variant.lock!
      rollback!("Only #{variant.stock} items available") if qty > variant.stock
      variant.update!(stock: variant.stock - qty)

      @order.order_items.build(
        product_id: product.id,
        product_variant_id: variant.id,
        product_name: product.name,
        price: variant.price,
        quantity: qty,
        total: (variant.price.to_d * qty).round(2, BigDecimal::ROUND_HALF_UP),
        gst_rate: product.gst_rate || GstCalculator.store_default_rate(@order.organization),
        hsn_code: product.hsn_code
      )

      { product_id: product.id, product_variant_id: variant.id, product_name: product.name, quantity: qty }
    end
  end

  def lock_coupon!
    return nil if @coupon_code.blank?

    coupon = Coupon.where(org_id: @order.org_id).find_by(code: @coupon_code.to_s.strip.upcase)
    rollback!("Coupon not found") unless coupon
    coupon.lock!
    coupon
  end

  def price!(items_payload, coupon)
    pricing = PricingService.calculate(
      items: items_payload,
      shipping_address: @shipping_address,
      coupon: coupon,
      user: @order.user,
      organization: @order.organization
    )
    rollback!(pricing[:error_message] || "Shipping serviceability check failed") unless pricing[:serviceable]

    below_minimum = PricingService.below_minimum_message(pricing)
    rollback!(below_minimum) if below_minimum

    if @order.cash_on_delivery?
      cod = CashOnDelivery.availability(organization: @order.organization, total: pricing[:total], address: @shipping_address)
      rollback!(cod.reason) unless cod.available
    end

    if @expected_total.present?
      # The total the shopper was shown, as their client sent it; anything that isn't a finite
      # amount (a formatted "₹1,299", "NaN") is refused rather than raising.
      expected = BigDecimal(@expected_total.to_s, exception: false)
      rollback!("The total shown at checkout couldn't be read. Please review your order and try again.") unless expected&.finite?
      expected = expected.round(2, BigDecimal::ROUND_HALF_UP)
      actual = BigDecimal(pricing[:total].to_s).round(2, BigDecimal::ROUND_HALF_UP)
      if expected != actual
        rollback!("Price update detected: The total amount has changed from #{Inr.format(expected)} to #{Inr.format(actual)}. Please review the updated amount before completing payment.")
      end
    end

    pricing
  rescue PricingService::PricingError => e
    rollback!(e.message)
  end

  def apply_pricing!(pricing, coupon)
    @order.coupon = coupon
    @order.coupon_code = coupon&.code
    @order.subtotal = pricing[:subtotal]
    @order.discount = pricing[:discount]
    @order.shipping_fee = pricing[:shipping_fee]
    @order.tax = pricing[:tax]
    @order.total = pricing[:total]
    @order.pricing_details = pricing[:pricing_details]
  end

  def rollback!(message)
    @order.errors.add(:base, message)
    raise ActiveRecord::Rollback
  end
end
