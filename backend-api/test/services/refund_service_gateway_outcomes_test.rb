# test/services/refund_service_gateway_outcomes_test.rb
# frozen_string_literal: true

require "test_helper"

# What RefundService does with each way Razorpay can answer a refund request. The rule being
# tested: when the answer shows the money did NOT move, the reservation is released; when the
# answer is ambiguous (it may have moved), the reservation is kept until reconciliation finds out.
class RefundServiceGatewayOutcomesTest < ActiveSupport::TestCase
  setup do
    @org = Organization.create!(name: "Test Store", slug: "test-store-#{SecureRandom.hex(4)}", is_active: true)
    @admin = User.create!(
      email_address: "admin_outcomes_#{SecureRandom.hex(4)}@test.local",
      password: "Password123!", password_confirmation: "Password123!",
      role: :owner, organization: @org, name: "Refund Admin"
    )
    @customer = User.create!(
      email_address: "cust_outcomes_#{SecureRandom.hex(4)}@test.local",
      password: "Password123!", password_confirmation: "Password123!",
      role: :customer, organization: @org, name: "Refund Customer"
    )
    @order = Order.create!(
      organization: @org, user: @customer, status: "confirmed", payment_status: "paid",
      shipping_address: { "full_name" => "Customer", "address" => "123 St" }.to_json
    )
    @payment = create_payment
  end

  def create_payment(amount: 1000.0, provider: "razorpay", status: "completed")
    @order.payments.create!(
      provider: provider,
      payment_reference: "order_test_#{SecureRandom.hex(6)}",
      gateway_payment_id: provider == "razorpay" ? "pay_test_#{SecureRandom.hex(6)}" : nil,
      amount: amount, currency: "INR", status: status,
      gateway_response: { "status" => "captured" }
    )
  end

  def key(prefix = "intent")
    "#{prefix}_#{SecureRandom.hex(6)}"
  end

  # A gateway whose refund_payment does whatever the block says.
  def gateway_that(&behaviour)
    gateway = Object.new
    gateway.define_singleton_method(:refund_payment) { |**args| behaviour.call(args) }
    gateway
  end

  def refund(amount: 400.0, idempotency_key: key, gateway: nil, payment: @payment)
    if gateway
      RazorpayGateway.stub(:for_store, gateway) do
        RefundService.process_refund(payment: payment, amount: amount, actor: @admin, idempotency_key: idempotency_key)
      end
    else
      RefundService.process_refund(payment: payment, amount: amount, actor: @admin, idempotency_key: idempotency_key)
    end
  end

  def operation_for(idempotency_key, payment: @payment)
    payment.refund_operations.find_by!(idempotency_key: idempotency_key)
  end

  def assert_reservation_kept(amount, payment: @payment)
    payment.reload
    assert_equal amount.to_f, payment.total_reserved_refund_amount.to_f, "the reserved amount"
    assert_equal payment.amount.to_f - amount.to_f, payment.remaining_refundable_amount.to_f, "what is left to refund"
    assert_equal 0.0, payment.total_refunded_amount.to_f, "nothing counts as refunded yet"
  end

  def assert_reservation_released(payment: @payment)
    payment.reload
    assert_equal 0.0, payment.total_reserved_refund_amount.to_f, "the reserved amount"
    assert_equal payment.amount.to_f, payment.remaining_refundable_amount.to_f, "the full amount can be refunded again"
  end

  # ---------------------------------------------------------------------------
  # A definite "no" releases the reservation
  # ---------------------------------------------------------------------------

  test "a 4xx rejection marks the refund failed and releases the reservation" do
    intent = key
    res = refund(idempotency_key: intent, gateway: gateway_that { |_| raise RazorpayGateway::ClientError.new("The payment id is invalid", http_code: 400, error_data: { "error" => { "code" => "BAD" } }) })

    assert_not res[:success]
    assert_equal :unprocessable_entity, res[:status_code]
    assert_equal "The payment id is invalid", res[:error]
    op = operation_for(intent)
    assert_equal "failed", op.status
    assert_equal "The payment id is invalid", op.last_error
    assert_reservation_released
  end

  test "a gateway error carrying a client-error code (400, 401, 403, 404, 422) also fails the refund and releases the reservation" do
    [400, 401, 403, 404, 422].each do |code|
      intent = key("client_#{code}")
      res = refund(idempotency_key: intent, amount: 100.0, gateway: gateway_that { |_| raise RazorpayGateway::GatewayError.new("Rejected with #{code}", http_code: code) })

      assert_not res[:success], "HTTP #{code}"
      assert_equal :unprocessable_entity, res[:status_code]
      assert_equal "failed", operation_for(intent).status
    end
    assert_reservation_released
  end

  test "a missing gateway configuration fails the refund and releases the reservation, since nothing was sent" do
    intent = key
    res = nil
    RazorpayGateway.stub(:for_store, nil) do
      res = RefundService.process_refund(payment: @payment, amount: 400.0, actor: @admin, idempotency_key: intent)
    end

    assert_not res[:success]
    assert_equal :unprocessable_entity, res[:status_code]
    assert_includes res[:error], "not configured"
    assert_equal "failed", operation_for(intent).status
    assert_reservation_released
  end

  test "a 2xx answer whose refund entity says failed fails the refund and releases the reservation" do
    intent = key
    res = refund(idempotency_key: intent, gateway: gateway_that { |_| OpenStruct.new(id: "rfnd_failed_1", status: "failed", to_h: { "id" => "rfnd_failed_1", "status" => "failed" }) })

    assert_not res[:success]
    assert_equal :unprocessable_entity, res[:status_code]
    assert_equal "Gateway refund marked failed", res[:error]
    assert_equal "failed", operation_for(intent).status
    assert_reservation_released
  end

  # ---------------------------------------------------------------------------
  # An ambiguous answer keeps the reservation for reconciliation
  # ---------------------------------------------------------------------------

  [
    RazorpayGateway::GatewayTimeoutError,
    RazorpayGateway::ConflictError,
    RazorpayGateway::ServerError,
    RazorpayGateway::NetworkTimeoutError,
    RazorpayGateway::MalformedResponseError,
  ].each do |error_class|
    test "#{error_class.name.demodulize} keeps the reservation and leaves the refund for reconciliation" do
      intent = key
      res = refund(idempotency_key: intent, gateway: gateway_that { |_| raise error_class.new("Ambiguous outcome", http_code: 502) })

      assert_not res[:success]
      assert_equal :service_unavailable, res[:status_code]
      assert_includes res[:error], "do not retry blindly"
      assert_equal "reconciliation_needed", operation_for(intent).status
      assert_reservation_kept(400.0)
    end
  end

  [Timeout::Error, Errno::ECONNRESET, Errno::ECONNREFUSED, SocketError].each do |failure|
    test "a raw #{failure.name} keeps the reservation and leaves the refund for reconciliation" do
      intent = key
      res = refund(idempotency_key: intent, gateway: gateway_that { |_| raise failure, "network trouble" })

      assert_not res[:success]
      assert_equal :service_unavailable, res[:status_code]
      assert_equal "reconciliation_needed", operation_for(intent).status
      assert_reservation_kept(400.0)
    end
  end

  test "a gateway error with any other code, or none, keeps the reservation for reconciliation" do
    [nil, 418, 302].each do |code|
      intent = key("other_#{code}")
      res = refund(idempotency_key: intent, amount: 100.0, gateway: gateway_that { |_| raise RazorpayGateway::GatewayError.new("Strange answer", http_code: code) })

      assert_not res[:success], "code #{code.inspect}"
      assert_equal :service_unavailable, res[:status_code]
      assert_includes res[:error], "gateway error"
      assert_equal "reconciliation_needed", operation_for(intent).status
    end
    assert_equal 300.0, @payment.reload.total_reserved_refund_amount.to_f
  end

  test "an unexpected exception keeps the reservation for reconciliation and is reported" do
    intent = key
    res = nil
    assert_error_reported(RuntimeError) do
      res = refund(idempotency_key: intent, gateway: gateway_that { |_| raise "something broke inside the gateway client" })
    end

    assert_not res[:success]
    assert_equal :internal_server_error, res[:status_code]
    assert_includes res[:error], "unexpected error"
    op = operation_for(intent)
    assert_equal "reconciliation_needed", op.status
    assert_includes op.last_error, "something broke"
    assert_reservation_kept(400.0)
  end

  test "a 2xx answer with a status nobody knows keeps the reservation for reconciliation" do
    intent = key
    res = refund(idempotency_key: intent, gateway: gateway_that { |_| OpenStruct.new(id: "rfnd_odd_1", status: "mystery", to_h: { "id" => "rfnd_odd_1", "status" => "mystery" }) })

    assert_not res[:success]
    assert_equal :service_unavailable, res[:status_code]
    assert_includes res[:error], "ambiguous status: mystery"
    assert_equal "reconciliation_needed", operation_for(intent).status
    assert_reservation_kept(400.0)
  end

  # ---------------------------------------------------------------------------
  # Through the real gateway class: its classification and the service's handling agree
  # ---------------------------------------------------------------------------

  def real_gateway
    RazorpayGateway.new(key_id: "rzp_test_fakekey", key_secret: "fakesecret", webhook_secret: "fakewebhook")
  end

  test "a 503 from Razorpay, through the real gateway, keeps the refund for reconciliation" do
    intent = key
    res = nil
    HTTParty.stub(:post, ->(*, **) { OpenStruct.new(code: 503, body: { "error" => { "description" => "Service unavailable" } }.to_json) }) do
      res = refund(idempotency_key: intent, gateway: real_gateway)
    end

    assert_equal :service_unavailable, res[:status_code]
    assert_equal "reconciliation_needed", operation_for(intent).status
    assert_reservation_kept(400.0)
  end

  test "a 400 from Razorpay, through the real gateway, fails the refund and releases the reservation" do
    intent = key
    res = nil
    HTTParty.stub(:post, ->(*, **) { OpenStruct.new(code: 400, body: { "error" => { "description" => "The refund amount is more than the captured amount" } }.to_json) }) do
      res = refund(idempotency_key: intent, gateway: real_gateway)
    end

    assert_equal :unprocessable_entity, res[:status_code]
    assert_includes res[:error], "more than the captured amount"
    assert_equal "failed", operation_for(intent).status
    assert_reservation_released
  end

  test "a dropped connection, through the real gateway, keeps the refund for reconciliation" do
    intent = key
    res = nil
    HTTParty.stub(:post, ->(*, **) { raise Errno::ECONNRESET }) do
      res = refund(idempotency_key: intent, gateway: real_gateway)
    end

    assert_equal :service_unavailable, res[:status_code]
    assert_equal "reconciliation_needed", operation_for(intent).status
    assert_reservation_kept(400.0)
  end

  # ---------------------------------------------------------------------------
  # Retrying with a key that already has an outcome
  # ---------------------------------------------------------------------------

  test "retrying a key whose refund awaits reconciliation is refused and creates nothing new" do
    intent = key
    refund(idempotency_key: intent, gateway: gateway_that { |_| raise RazorpayGateway::ServerError.new("down", http_code: 500) })

    res = refund(idempotency_key: intent, gateway: gateway_that { |_| flunk "Razorpay must not be called again" })

    assert_not res[:success]
    assert_equal :conflict, res[:status_code]
    assert_includes res[:error], "pending gateway reconciliation"
    assert_equal 1, @payment.refund_operations.count
    assert_reservation_kept(400.0)
  end

  test "retrying a key whose refund failed is refused and asks for a new key" do
    intent = key
    refund(idempotency_key: intent, gateway: gateway_that { |_| raise RazorpayGateway::ClientError.new("Invalid request", http_code: 400) })

    res = refund(idempotency_key: intent, gateway: gateway_that { |_| flunk "Razorpay must not be called again" })

    assert_not res[:success]
    assert_equal :unprocessable_entity, res[:status_code]
    assert_includes res[:error], "previously failed: Invalid request"
    assert_equal 1, @payment.refund_operations.count
  end

  test "an amount of zero or less is refused before anything is reserved" do
    ["0", 0, "-5", -5.0].each do |amount|
      res = refund(amount: amount, gateway: gateway_that { |_| flunk "Razorpay must not be called" })

      assert_not res[:success], "amount #{amount.inspect}"
      assert_equal :unprocessable_entity, res[:status_code]
      assert_equal "Refund amount must be greater than zero", res[:error]
    end
    assert_equal 0, @payment.refund_operations.count
  end

  # ---------------------------------------------------------------------------
  # A refund that settles while other reservations are open
  # ---------------------------------------------------------------------------

  test "a refund that settles while other reservations still cover the rest of the payment flags the payment for review" do
    first = @payment.refund_operations.create!(amount: BigDecimal("600"), currency: "INR", status: "submitted", idempotency_key: key, requested_by: @admin)
    @payment.refund_operations.create!(amount: BigDecimal("600"), currency: "INR", status: "submitted", idempotency_key: key, requested_by: @admin)

    assert RefundService.apply_refund_success!(refund_op: first, gateway_refund_id: "rfnd_overcommit_1", gateway_response: { "id" => "rfnd_overcommit_1", "status" => "processed" })

    @payment.reload
    assert @payment.financial_discrepancy?, "the payment is flagged"
    assert_equal "partially_refunded", @payment.status
    assert_equal "payment_requires_review", @order.reload.status
    assert_equal "processed", first.reload.status
  end

  # ---------------------------------------------------------------------------
  # Recording a refund by hand (cash on delivery)
  # ---------------------------------------------------------------------------

  def manual_refund(payment:, amount: 100.0, refund_method: "upi", reference: nil, idempotency_key: key("manual"))
    RefundService.record_manual_refund(
      payment: payment, amount: amount, refund_method: refund_method, reference: reference,
      actor: @admin, idempotency_key: idempotency_key
    )
  end

  def cash_payment(status: "completed")
    create_payment(provider: "cash_on_delivery", status: status)
  end

  test "a manual refund is only for a payment collected in cash" do
    res = manual_refund(payment: @payment)

    assert_not res[:success]
    assert_equal :unprocessable_entity, res[:status_code]
    assert_includes res[:error], "cash on delivery"
    assert_equal 0, @payment.refund_operations.count
  end

  test "a manual refund needs a refund method that a person can carry out" do
    cash = cash_payment
    ["razorpay", "", nil, "cheque"].each do |method|
      res = manual_refund(payment: cash, refund_method: method)

      assert_not res[:success], "method #{method.inspect}"
      assert_includes res[:error], "UPI, bank transfer or cash"
    end
    assert_equal 0, cash.refund_operations.count
  end

  test "a manual refund's reference may not exceed 100 characters" do
    cash = cash_payment

    too_long = manual_refund(payment: cash, reference: "x" * 101)
    assert_not too_long[:success]
    assert_includes too_long[:error], "Reference is too long"

    just_fits = manual_refund(payment: cash, reference: "x" * 100)
    assert just_fits[:success]
    assert_equal "x" * 100, just_fits[:refund_operation].external_reference
  end

  test "repeating a recorded manual refund returns the same one, and repeating an unfinished key is a conflict" do
    cash = cash_payment
    intent = key("manual")
    first = manual_refund(payment: cash, idempotency_key: intent, amount: 40.0)
    assert first[:success]

    again = manual_refund(payment: cash, idempotency_key: intent, amount: 40.0)
    assert again[:success]
    assert again[:is_reused]
    assert_equal first[:refund_operation].id, again[:refund_operation].id
    assert_equal 1, cash.refund_operations.count

    stuck = cash.refund_operations.create!(amount: BigDecimal("10"), currency: "INR", status: "requested", idempotency_key: key("manual"), refund_method: "upi")
    res = manual_refund(payment: cash, idempotency_key: stuck.idempotency_key, amount: 10.0)
    assert_not res[:success]
    assert_equal :conflict, res[:status_code]
    assert_includes res[:error], "already recorded and is requested"
  end

  test "a manual refund is refused while the payment has a refund discrepancy" do
    cash = cash_payment
    cash.update!(financial_discrepancy: true)

    res = manual_refund(payment: cash)

    assert_not res[:success]
    assert_includes res[:error], "refund discrepancy"
    assert_equal 0, cash.refund_operations.count
  end

  test "a manual refund is refused unless the payment was completed" do
    pending = cash_payment(status: "pending")

    res = manual_refund(payment: pending)

    assert_not res[:success]
    assert_includes res[:error], "Only completed payments can be refunded (current status: pending)"
  end

  test "a manual refund of nothing, or of more than is left, is refused" do
    cash = cash_payment

    zero = manual_refund(payment: cash, amount: 0)
    assert_not zero[:success]
    assert_equal "Refund amount must be greater than zero", zero[:error]

    assert manual_refund(payment: cash, amount: 900.0)[:success]
    too_much = manual_refund(payment: cash, amount: 150.0)
    assert_not too_much[:success]
    assert_equal :unprocessable_entity, too_much[:status_code]
    assert_includes too_much[:error], "exceeds what's left to refund"
    assert_equal 1, cash.refund_operations.count
  end
end
