# frozen_string_literal: true

# A store's business settings: the JSON document in organizations.business_settings that holds
# its shipping, tax, invoice numbering, cash on delivery, returns, delivery estimate and staff
# email policies. The owner saves only what they changed; this class lays that over the defaults
# (#effective). BusinessSettingsValidator checks what is saved.
class BusinessSettings
  DEFAULTS = {
    "shipping_flat_rate" => 50.00,
    "free_shipping_threshold" => 999.00,
    "remote_surcharge" => 100.00,
    "tax_rate" => 0.18,
    "prices_include_tax" => true,
    "gst_state" => nil,
    "shipping_tax_method" => "highest_rate",
    "invoice_prefix" => "INV",
    "credit_note_prefix" => "CN",
    "auto_refund_duplicate_payments" => false,
    "return_window_days" => 14,
    # Cash on delivery (CashOnDelivery): off until the store turns it on; the largest order
    # total it will send unpaid, nil for no limit.
    "cod_enabled" => false,
    "cod_max_order_value" => nil,
    # Staff who receive new-order, payment-review and return emails (up to 5 addresses).
    # Empty means the store's support email is used.
    "order_notification_emails" => [],
    # Ask each customer to review their order once it has been delivered (ReviewRequestJob): on
    # unless the store turns it off.
    "review_requests_enabled" => true,
  }.freeze

  # The settings as they are saved. The review request switch is stored as a real boolean (what
  # the hourly job's database query compares): "0", "f", "false" and "off" are off, an unset
  # value is on, and so is any other text. A new Hash when it changes, otherwise the one given.
  def self.normalize(saved)
    return saved unless saved.is_a?(Hash) && saved.key?("review_requests_enabled")

    saved.merge("review_requests_enabled" => ActiveModel::Type::Boolean.new.cast(saved["review_requests_enabled"]) != false)
  end

  def initialize(saved)
    @saved = saved
  end

  # The settings as the store runs on them: the defaults with what was saved laid over them.
  # A new copy on every call.
  def effective
    ConfigOverlay.apply(DEFAULTS, @saved)
  end

  # Whether delivered orders are emailed a request to review them. On unless the store turned it off.
  def review_requests_enabled?
    ActiveModel::Type::Boolean.new.cast(effective.fetch("review_requests_enabled", true)) != false
  end
end
