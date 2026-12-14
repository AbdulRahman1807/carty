require "test_helper"

class RazorpayWebhookEventTest < ActiveSupport::TestCase
  def parse(body, **options) = RazorpayWebhookEvent.parse(body.to_json, **options)

  test "reads the event type and the payment's gateway ids" do
    event = parse({ "event" => "payment.captured", "payload" => { "payment" => { "entity" => { "id" => "pay_1", "order_id" => "order_1" } } } })

    assert_equal "payment.captured", event.type
    assert_equal "order_1", event.gateway_order_id
    assert_equal "pay_1", event.gateway_payment_id
    assert event.about_a_payment?
  end

  test "a refund event names its payment through the refund" do
    event = parse({ "event" => "refund.processed", "payload" => { "refund" => { "entity" => { "id" => "rfnd_1", "payment_id" => "pay_9" } } } })

    assert_equal "pay_9", event.gateway_payment_id
    assert_equal({ "id" => "rfnd_1", "payment_id" => "pay_9" }, event.refund_entity)
  end

  test "an event naming no order or payment is not about a payment" do
    assert_not parse({ "event" => "ping", "payload" => {} }).about_a_payment?
  end

  test "the id is the body's event_id, else its id, else the delivery header, else a generated one" do
    assert_equal "evt_a", parse({ "event_id" => "evt_a", "id" => "evt_b" }, fallback_id: "evt_h").id
    assert_equal "evt_b", parse({ "id" => "evt_b" }, fallback_id: "evt_h").id
    assert_equal "evt_h", parse({}, fallback_id: "evt_h").id
    assert_match(/\Aevt_\h{24}\z/, parse({}).id)
  end

  test "a body that isn't JSON is read as empty" do
    event = RazorpayWebhookEvent.parse("not json")

    assert_nil event.type
    assert_not event.about_a_payment?
  end

  test "an event with no id gets the same id each time it is delivered" do
    body = { "event" => "payment.captured", "payload" => {} }.to_json

    assert_equal RazorpayWebhookEvent.parse(body).id, RazorpayWebhookEvent.parse(body).id
    assert_not_equal RazorpayWebhookEvent.parse(body).id, RazorpayWebhookEvent.parse(body.sub("captured", "failed")).id
  end
end
