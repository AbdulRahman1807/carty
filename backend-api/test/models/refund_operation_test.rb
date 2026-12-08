require "test_helper"

class RefundOperationTest < ActiveSupport::TestCase
  setup do
    @order = Order.create!(user: users(:customer), organization: organizations(:default), status: "confirmed", payment_status: "paid", shipping_address: "{}")
    @payment = @order.payments.create!(provider: "razorpay", payment_reference: "order_ro_1", amount: 100, currency: "INR", status: "completed")
  end

  def refund(attributes = {})
    @payment.refund_operations.create!({ amount: 10, currency: "INR", status: "submitted", idempotency_key: "key_#{SecureRandom.hex(6)}" }.merge(attributes))
  end

  test "idempotency keys are 10 to 128 plain characters" do
    assert RefundOperation.valid_idempotency_key?("refund-order_42:attempt.1")
    assert RefundOperation.valid_idempotency_key?("a" * 128)

    assert_not RefundOperation.valid_idempotency_key?("short")
    assert_not RefundOperation.valid_idempotency_key?("a" * 129)
    assert_not RefundOperation.valid_idempotency_key?("has a space inside")
    assert_not RefundOperation.valid_idempotency_key?("line\nbreak-and-more")
    assert_not RefundOperation.valid_idempotency_key?(nil)
    assert_not RefundOperation.valid_idempotency_key?(1_234_567_890)
  end

  test "an observation from the gateway is counted and remembered" do
    operation = refund

    freeze_time do
      operation.record_gateway_observation!("processed")

      assert_equal 1, operation.reload.observation_generation
      assert_equal "processed", operation.last_gateway_status
      assert_equal Time.current, operation.last_gateway_observed_at
    end

    operation.record_gateway_observation!("failed")
    assert_equal 2, operation.reload.observation_generation
  end

  test "a payment finds the refund a gateway event is about by refund id, then by idempotency key" do
    by_id = refund(gateway_refund_id: "rfnd_1")
    by_key = refund(idempotency_key: "intent-key-0001")

    assert_equal by_id, @payment.find_refund_operation(gateway_refund_id: "rfnd_1", idempotency_key: "intent-key-0001")
    assert_equal by_key, @payment.find_refund_operation(gateway_refund_id: "rfnd_unknown", idempotency_key: "intent-key-0001")
    assert_equal by_key, @payment.find_refund_operation(gateway_refund_id: nil, idempotency_key: "intent-key-0001")
    assert_nil @payment.find_refund_operation(gateway_refund_id: "rfnd_unknown", idempotency_key: nil)
    assert_nil @payment.find_refund_operation(gateway_refund_id: nil, idempotency_key: "")
  end
end
