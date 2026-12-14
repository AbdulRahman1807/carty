# frozen_string_literal: true

# A Razorpay webhook delivery, read from its raw body. The body has already been authenticated
# (RazorpayGateway#verify_webhook_signature); this only knows where things are in it.
class RazorpayWebhookEvent
  attr_reader :id, :payload

  # fallback_id: the delivery's X-Razorpay-Event-Id header, used when the body carries no id.
  # A body that isn't JSON is read as empty, which names no payment and so is ignored.
  def self.parse(raw_body, fallback_id: nil)
    payload = begin
      JSON.parse(raw_body)
    rescue JSON::ParserError
      {}
    end
    new(payload, fallback_id, raw_body)
  end

  def initialize(payload, fallback_id, raw_body = nil)
    @payload = payload
    @id = payload["event_id"] || payload["id"] || fallback_id || digest_id(raw_body || payload.to_json)
  end

  # "payment.captured", "refund.processed", ...
  def type = payload["event"]

  def payment_entity = payload.dig("payload", "payment", "entity") || {}

  def refund_entity = payload.dig("payload", "refund", "entity") || {}

  def gateway_order_id = payment_entity["order_id"]

  def gateway_payment_id = payment_entity["id"] || refund_entity["payment_id"]

  # False for a ping or an event about nothing we hold.
  def about_a_payment? = gateway_order_id.present? || gateway_payment_id.present?

  private

  # An event that names no id is identified by its (signature-checked) body, so Razorpay's
  # redelivery of it is recognised.
  def digest_id(body) = "evt_#{Digest::SHA256.hexdigest(body.to_s).first(24)}"
end
