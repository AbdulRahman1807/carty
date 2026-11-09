# frozen_string_literal: true

# Checks the RazorpayGateway + PaymentCaptureCheck code against the REAL Razorpay API in TEST
# mode. Refuses to run with live keys. It makes no payments and no refunds; its only writes
# are one ₹1 test-mode order (left unpaid; it expires on its own) and one capture attempt on
# an already-captured test payment, which Razorpay is expected to reject.
#
#   bin/rails razorpay:smoke
namespace :razorpay do
  desc "Smoke-test the Razorpay integration against test mode (refuses live keys)"
  task smoke: :environment do
    gateway = RazorpayGateway.for_store(Organization.current_store)
    abort("No Razorpay credentials configured") unless gateway&.key_id.present? && gateway.key_secret.present?
    abort("Refusing to run: key is not a test-mode key (rzp_test_...)") unless gateway.key_id.start_with?("rzp_test_")
    abort("Refusing to run: gateway is in mock mode") if gateway.mock_mode?

    results = []
    check = lambda do |name, &blk|
      outcome = blk.call
      results << [name, "PASS", outcome]
    rescue StandardError => e
      results << [name, "FAIL", "#{e.class}: #{e.message}"]
    end
    expect = ->(cond, msg) { raise msg unless cond }
    api_get = lambda do |path|
      r = HTTParty.get("https://api.razorpay.com/v1/#{path}", basic_auth: { username: gateway.key_id, password: gateway.key_secret }, timeout: 15)
      raise "GET #{path} -> HTTP #{r.code}" unless r.code == 200
      JSON.parse(r.body)
    end

    # 1. Order creation + read-back (shape our checkout relies on)
    order_id = nil
    check.call("create_order returns a created ₹1 INR order") do
      o = gateway.create_order(amount_paise: 100, currency: "INR", receipt: "smoke-#{SecureRandom.hex(4)}")
      order_id = o.id
      expect.call(o.id.to_s.start_with?("order_"), "unexpected id #{o.id}")
      expect.call(o.amount.to_i == 100 && o.currency == "INR" && o.status == "created", "unexpected order #{o.to_h.slice('amount', 'currency', 'status')}")
      o.id
    end
    check.call("fetched order matches") do
      o = api_get.call("orders/#{order_id}")
      expect.call(o["amount"] == 100 && o["status"] == "created", o.slice("amount", "status").inspect)
      "status=#{o['status']}"
    end

    # 2. Real captured test payment (from your QA runs)
    captured = nil
    check.call("found a captured test payment to inspect") do
      items = api_get.call("payments?count=25")["items"] || []
      captured = items.find { |p| p["status"] == "captured" && p["order_id"].present? }
      raise "no captured test payment with an order in the last 25 payments" unless captured
      "#{captured['id']} (#{captured['amount']} #{captured['currency']})"
    end

    if captured
      local = Payment.new(payment_reference: captured["order_id"], amount: captured["amount"].to_d / 100, currency: captured["currency"])

      check.call("fetch_payment returns every field PaymentCaptureCheck requires") do
        data = gateway.fetch_payment(captured["id"]).to_h.stringify_keys
        missing = %w[id order_id amount currency status].reject { |k| data[k].present? }
        expect.call(missing.empty?, "missing #{missing.join(', ')}")
        "status=#{data['status']}"
      end

      check.call("strict capture check: matching payment => :captured") do
        r = PaymentCaptureCheck.call(gateway: gateway, payment: local, gateway_payment_id: captured["id"])
        expect.call(r.captured?, "got #{r.outcome} (#{r.message})")
        r.outcome
      end

      check.call("strict capture check: wrong amount => :mismatch") do
        wrong = Payment.new(payment_reference: captured["order_id"], amount: local.amount + 1, currency: local.currency)
        r = PaymentCaptureCheck.call(gateway: gateway, payment: wrong, gateway_payment_id: captured["id"])
        expect.call(r.mismatch?, "got #{r.outcome}")
        r.message
      end

      check.call("strict capture check: payment from another order => :mismatch") do
        other = Payment.new(payment_reference: order_id, amount: local.amount, currency: local.currency)
        r = PaymentCaptureCheck.call(gateway: gateway, payment: other, gateway_payment_id: captured["id"])
        expect.call(r.mismatch?, "got #{r.outcome}")
        r.message
      end

      check.call("second capture of a captured payment is rejected by Razorpay (no double capture)") do
        gateway.capture_payment(payment_id: captured["id"], amount_paise: captured["amount"], currency: captured["currency"])
        raise "Razorpay accepted a second capture"
      rescue RazorpayGateway::ClientError => e
        "rejected: #{e.message.truncate(120)}"
      end

      check.call("refund listing for the payment is readable") do
        r = gateway.fetch_all_payment_refunds(payment_id: captured["id"], max_pages: 1)
        "#{r.item_count} refund(s), complete=#{r.complete?}"
      end
    end

    width = results.map { |r| r[0].length }.max
    results.each { |name, status, info| puts "#{status.ljust(4)}  #{name.ljust(width)}  #{info}" }
    abort("razorpay:smoke: #{results.count { |r| r[1] == 'FAIL' }} check(s) failed") if results.any? { |r| r[1] == "FAIL" }
  end
end
