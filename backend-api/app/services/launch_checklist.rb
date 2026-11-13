# frozen_string_literal: true

# What a store needs before it can take real orders, as a list of checks. Shown on the admin
# dashboard (GET /api/v1/admin/launch_checklist) and run before handing a store to a client
# (bin/rails store:launch_check). Read-only: it reports, it never changes settings.
#
# Statuses: "ok"; "warn" (works, but worth a look, e.g. test-mode payments); "fail" (customers
# can't order or the store isn't compliant until it's fixed). `ready` is true when nothing fails.
class LaunchChecklist
  Item = Struct.new(:key, :label, :status, :detail, :action, keyword_init: true) do
    def as_json(*) = to_h.transform_keys(&:to_s)
  end

  # Admin-panel routes for the fix, so the dashboard can link straight to it.
  ACTIONS = {
    legal: "/admin/settings?tab=legal",
    gst: "/admin/settings?tab=legal",
    support_email: "/admin/settings?tab=store",
    payments: "/admin/settings?tab=payments",
    products: "/admin/products",
    status: "/admin/settings?tab=status",
  }.freeze

  def self.for(store, user: nil)
    new(store, user).items
  end

  def self.ready?(items)
    items.none? { |i| i.status == "fail" }
  end

  def initialize(store, user)
    @store = store
    @user = user
    @gateway = RazorpayGateway.for_store(store)
  end

  def items
    list = [legal, gst, support_email, order_notifications, payments_connected, webhook_secret, webhook_delivery, products, store_status]
    list << owner_email if @user
    list
  end

  private

  def item(key, label, status, detail, action = nil)
    Item.new(key: key.to_s, label: label, status: status, detail: detail, action: action)
  end

  def legal
    missing = @store.missing_legal_disclosures
    return item(:legal, "Legal details", "ok", "Legal entity, registered address and grievance officer are set.", ACTIONS[:legal]) if missing.empty?

    item(:legal, "Legal details", "fail", "Missing: #{missing.map { |m| m.tr('_', ' ') }.join(', ')}. Required by the Consumer Protection (E-Commerce) Rules, 2020.", ACTIONS[:legal])
  end

  def gst
    gstin = GstCalculator.gstin(@store)
    if GstCalculator.demo_gstin?(gstin)
      return item(:gst, "GST registration", "fail", "The GSTIN is the example #{gstin}; enter the store's own GSTIN.", ACTIONS[:gst])
    end

    case GstCalculator.registration_status(@store)
    when :exempt then item(:gst, "GST registration", "ok", "Store is marked GST-exempt: no GST is charged.", ACTIONS[:gst])
    when :configured then item(:gst, "GST registration", "ok", "Registered in #{GstCalculator.seller_state(@store)}.", ACTIONS[:gst])
    else item(:gst, "GST registration", "fail", "No GST state or GSTIN: checkout refuses orders until one is set (or the store is marked GST-exempt).", ACTIONS[:gst])
    end
  end

  def support_email
    email = @store.support_email
    return item(:support_email, "Customer support email", "ok", "Customer emails show #{email} and replies go there.", ACTIONS[:support_email]) if email.present?

    item(:support_email, "Customer support email", "fail", "Not set: order emails have no contact address and customers can't reply.", ACTIONS[:support_email])
  end

  def order_notifications
    recipients = @store.order_notification_recipients
    if recipients.empty?
      return item(:order_notifications, "Order notifications", "warn",
                  "Nobody gets new-order, payment-review or return emails. Add order notification emails (or a support email).", ACTIONS[:support_email])
    end

    item(:order_notifications, "Order notifications", "ok", "New orders, payment reviews and returns are emailed to #{recipients.join(', ')}.", ACTIONS[:support_email])
  end

  def payments_connected
    unless @gateway&.configured?
      return item(:payments, "Payments connected", "fail", "Razorpay keys aren't set on the server, so customers can't pay.", ACTIONS[:payments])
    end
    return item(:payments, "Payments connected", "ok", "Razorpay live mode (key ••••#{@gateway.key_id_hint}).", ACTIONS[:payments]) if @gateway.mode == "live"

    item(:payments, "Payments connected", "warn", "Razorpay is in TEST mode: no real money is collected. Switch to live keys before launch.", ACTIONS[:payments])
  end

  def webhook_secret
    if @gateway&.webhook_configured?
      return item(:webhook_secret, "Payment webhooks", "ok", "Webhook secret is set.", ACTIONS[:payments])
    end

    item(:webhook_secret, "Payment webhooks", "fail", "RAZORPAY_WEBHOOK_SECRET isn't set: late captures, failures and refunds aren't picked up.", ACTIONS[:payments])
  end

  def webhook_delivery
    last = PaymentEvent.joins(payment: :order).where(orders: { org_id: @store.id }).maximum(:created_at)
    return item(:webhook_delivery, "Webhook received", "ok", "Last webhook processed #{last.in_time_zone('Asia/Kolkata').strftime('%-d %b %Y, %H:%M IST')}.", ACTIONS[:payments]) if last

    item(:webhook_delivery, "Webhook received", "warn", "No webhook has been processed yet. Make a test payment to confirm Razorpay can reach the store.", ACTIONS[:payments])
  end

  def products
    count = Product.where(org_id: @store.id, status: "active").joins(:variants).merge(ProductVariant.where(is_active: true).where("stock > 0")).distinct.count
    return item(:products, "Products for sale", "ok", "#{count} active #{'product'.pluralize(count)} in stock.", ACTIONS[:products]) if count.positive?

    item(:products, "Products for sale", "fail", "No active product with stock.", ACTIONS[:products])
  end

  def store_status
    return item(:status, "Store status", "ok", "Published: the storefront is open.", ACTIONS[:status]) if @store.published?

    item(:status, "Store status", "warn", "In draft: the storefront isn't open to the public yet.", ACTIONS[:status])
  end

  def owner_email
    return item(:owner_email, "Your email verified", "ok", "#{@user.email_address} is verified.") if @user.email_verified?

    item(:owner_email, "Your email verified", "warn", "Verify #{@user.email_address} to publish the store and receive account emails.")
  end
end
