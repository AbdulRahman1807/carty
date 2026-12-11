# frozen_string_literal: true

module Notifications
  # Every transactional email the store sends, in one place: what it's about (the record it
  # hangs off), who receives it and which mailer builds it. NotificationJob delivers them;
  # NotificationDelivery guarantees each type is sent at most once per record and dedupe_key (its
  # unique index), so a status saved twice never emails twice. Most types have no dedupe_key: once
  # per record. A type that can rightly recur about one record (an order flagged for review again
  # after its earlier review was resolved) names the occurrence with `dedupe_key`.
  #
  # Audiences:
  #   :customer - the shopper on the order; skipped for deleted/anonymised accounts.
  #   :staff    - the store's order notification recipients
  #               (Organization#order_notification_recipients), sent as one email.
  module Catalog
    Entry = Struct.new(:type, :record_class, :audience, :recipients, :build, :dedupe_key, keyword_init: true) do
      def customer? = audience == :customer
      def staff? = audience == :staff
    end

    order_customer = ->(order) { [order.customer_email] }
    order_staff = ->(order) { order.organization&.order_notification_recipients || [] }
    return_customer = ->(order_return) { [order_return.order&.customer_email] }
    return_staff = ->(order_return) { order_return.order&.organization&.order_notification_recipients || [] }
    # One review alert per time the order was flagged (Order#payment_review_flag_id), and one per
    # reconciliation anomaly (ReconciliationAnomalyRecorder).
    review_flag = lambda { |order, params|
      params["anomaly_id"] ? "anomaly:#{params['anomaly_id']}" : "review:#{order.payment_review_flag_id}"
    }

    ENTRIES = [
      # ---- Customer: orders and payments ----
      Entry.new(type: "order_confirmation", record_class: "Order", audience: :customer, recipients: order_customer,
                build: ->(order, _params) { CustomerMailer.order_confirmation(order) }),
      Entry.new(type: "order_payment_request", record_class: "Order", audience: :customer, recipients: order_customer,
                build: ->(order, _params) { CustomerMailer.order_payment_request(order) }),
      Entry.new(type: "payment_failed", record_class: "Payment", audience: :customer,
                recipients: ->(payment) { [payment.order&.customer_email] },
                build: ->(payment, _params) { CustomerMailer.payment_failed(payment.order, payment) }),
      Entry.new(type: "payment_requires_review", record_class: "Order", audience: :customer, recipients: order_customer,
                dedupe_key: review_flag,
                build: lambda { |order, params|
                  payment = Payment.find_by(id: params["payment_id"]) || order.payments.order(:created_at).last
                  CustomerMailer.payment_requires_review(order, payment)
                }),
      Entry.new(type: "refund_processed", record_class: "RefundOperation", audience: :customer,
                recipients: ->(refund_op) { [refund_op.payment&.order&.customer_email] },
                build: ->(refund_op, _params) { CustomerMailer.refund_processed(refund_op.payment&.order, refund_op.payment, refund_op) }),
      Entry.new(type: "order_shipped", record_class: "Order", audience: :customer, recipients: order_customer,
                build: ->(order, _params) { CustomerMailer.order_shipped(order) }),
      Entry.new(type: "order_delivered", record_class: "Order", audience: :customer, recipients: order_customer,
                build: ->(order, _params) { CustomerMailer.order_delivered(order) }),
      Entry.new(type: "review_request", record_class: "Order", audience: :customer, recipients: order_customer,
                build: ->(order, _params) { CustomerMailer.review_request(order) }),
      Entry.new(type: "back_in_stock", record_class: "StockAlert", audience: :customer,
                recipients: ->(alert) { [alert.user&.email_address] },
                build: ->(alert, _params) { CustomerMailer.back_in_stock(alert) }),
      Entry.new(type: "order_cancelled", record_class: "Order", audience: :customer, recipients: order_customer,
                build: lambda { |order, params|
                  CustomerMailer.order_cancelled(order, cancelled_by: params["cancelled_by"], refund_amount: params["refund_amount"],
                                                        undelivered: params["undelivered"])
                }),

      # ---- Customer: returns ----
      Entry.new(type: "return_requested", record_class: "OrderReturn", audience: :customer, recipients: return_customer,
                build: ->(order_return, _params) { CustomerMailer.return_requested(order_return) }),
      Entry.new(type: "return_approved", record_class: "OrderReturn", audience: :customer, recipients: return_customer,
                build: ->(order_return, _params) { CustomerMailer.return_approved(order_return) }),
      Entry.new(type: "return_rejected", record_class: "OrderReturn", audience: :customer, recipients: return_customer,
                build: ->(order_return, params) { CustomerMailer.return_rejected(order_return, reason: params["reason"]) }),
      Entry.new(type: "return_received", record_class: "OrderReturn", audience: :customer, recipients: return_customer,
                build: ->(order_return, _params) { CustomerMailer.return_received(order_return) }),

      # ---- Staff ----
      Entry.new(type: "staff_new_order", record_class: "Order", audience: :staff, recipients: order_staff,
                build: ->(order, params) { StoreMailer.new_order(order, to: params["recipients"]) }),
      Entry.new(type: "staff_payment_review", record_class: "Order", audience: :staff, recipients: order_staff,
                dedupe_key: review_flag,
                build: ->(order, params) { StoreMailer.payment_review(order, reason: params["reason"], to: params["recipients"]) }),
      Entry.new(type: "staff_duplicate_payment", record_class: "Payment", audience: :staff,
                recipients: ->(payment) { payment.order&.organization&.order_notification_recipients || [] },
                build: ->(payment, params) { StoreMailer.duplicate_payment(payment, to: params["recipients"]) }),
      Entry.new(type: "staff_refund_attention", record_class: "RefundOperation", audience: :staff,
                recipients: ->(refund_op) { refund_op.payment&.order&.organization&.order_notification_recipients || [] },
                build: ->(refund_op, params) { StoreMailer.refund_attention(refund_op, to: params["recipients"]) }),
      Entry.new(type: "staff_return_requested", record_class: "OrderReturn", audience: :staff, recipients: return_staff,
                build: ->(order_return, params) { StoreMailer.return_requested(order_return, to: params["recipients"]) }),
    ].index_by(&:type).freeze

    def self.fetch(type)
      ENTRIES.fetch(type.to_s) { raise ArgumentError, "Unknown notification type: #{type.inspect}" }
    end

    def self.types = ENTRIES.keys
  end
end
