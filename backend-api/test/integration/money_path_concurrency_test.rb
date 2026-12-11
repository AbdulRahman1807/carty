# frozen_string_literal: true

require "test_helper"

# F44: races on the money and stock paths, run for real. Rows are committed and each thread uses
# its own database connection, so the row locks the services take are what keeps the threads
# apart (inside transactional fixtures every thread would share one connection and run one after
# the other, and these tests would pass with the locks removed). Each test starts its threads
# together on a barrier, uses fewer threads than the connection pool, and checks exact counts.
class MoneyPathConcurrencyTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  self.use_transactional_tests = false

  # What these tests write, children before parents, so foreign keys allow the deletes in this
  # order. Only rows added during the test are deleted (ids not there at setup; fixture ids are
  # hashes, larger than the ids new rows get, so "above the largest id" would miss them); the
  # fixtures the rest of the suite shares stay. A table missing from this list fails the test.
  WRITTEN_TABLES = %w[
    payment_events order_fulfillment_events notification_deliveries activity_events reconciliation_anomalies
    refund_operations payments credit_notes invoice_sequences order_return_items order_returns coupon_redemptions order_items orders
    cart_migrations cart_items carts review_reports reviews addresses user_sessions wishlist_items stock_alerts
    product_variants friendly_id_slugs products categories coupons users organizations
  ].freeze

  def self.id_tables
    @id_tables ||= begin
      connection = ActiveRecord::Base.connection
      connection.tables.select { |t| %i[integer bigint].include?(connection.columns(t).find { |c| c.name == "id" }&.type) }
    end
  end

  def ids_now
    connection = ActiveRecord::Base.connection
    self.class.id_tables.index_with { |t| connection.select_values("SELECT id FROM #{connection.quote_table_name(t)}").to_set }
  end

  setup { @kept = ids_now }

  teardown do
    next unless @kept # setup failed before recording

    connection = ActiveRecord::Base.connection
    WRITTEN_TABLES.each do |t|
      kept = @kept.fetch(t)
      condition = kept.empty? ? "" : " WHERE id NOT IN (#{kept.map(&:to_i).join(', ')})"
      connection.delete("DELETE FROM #{connection.quote_table_name(t)}#{condition}")
    end
    left = ids_now.reject { |t, ids| ids.subset?(@kept.fetch(t)) }.keys
    assert_empty left, "rows left behind in tables missing from WRITTEN_TABLES"
  end

  setup do
    suffix = SecureRandom.hex(4)
    @org = Organization.create!(name: "Race #{suffix}", slug: "race-#{suffix}", is_active: true, status: "published",
                                business_settings: { "gst_state" => "Karnataka", "return_window_days" => 7 })
    @admin = User.create!(email_address: "race-admin-#{suffix}@example.com", password: "password123", role: "owner", organization: @org)
    @customer = User.create!(email_address: "race-cust-#{suffix}@example.com", password: "password123", role: "customer",
                             organization: @org, email_verified_at: Time.current)
    category = Category.create!(name: "Race Cat #{suffix}", organization: @org)
    @product = Product.new(name: "Race Tee #{suffix}", category: category, organization: @org, status: "active")
    @product.variants.build(name: "M", sku: "RACE-#{suffix}", price: 500, stock: 10, is_active: true)
    @product.save!
    @variant = @product.variants.first
  end

  # Runs the block in `count` threads that start together, each on its own connection, and
  # returns what each returned (or the error it raised).
  def race(count = 2, &block)
    barrier = Concurrent::CyclicBarrier.new(count)
    results = Concurrent::Array.new
    count.times.map do |i|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          barrier.wait(10)
          results << block.call(i)
        rescue StandardError => e
          results << e
        end
      end
    end.each(&:join)
    results.to_a
  end

  # Holds a race window open where it is too narrow to hit by chance: a racing thread that sets
  # Thread.current[:pauses] ({ sql pattern => seconds }) sleeps that long after each of its
  # queries matching a pattern, so the other threads' work lands in between.
  def with_pauses(&)
    pause = lambda do |*, payload|
      Thread.current[:pauses]&.each { |pattern, seconds| sleep(seconds) if pattern.match?(payload[:sql]) }
    end
    ActiveSupport::Notifications.subscribed(pause, "sql.active_record", &)
  end

  def order_of(quantity, status: "confirmed", payment_status: "paid")
    order = Order.create!(user: @customer, organization: @org, shipping_address: { email: @customer.email_address }.to_json)
    order.order_items.create!(product: @product, product_variant: @variant, product_name: @product.name, price: 500,
                              quantity: quantity, total: 500 * quantity)
    @variant.update!(stock: @variant.stock - quantity)
    order.update_columns(status: status, payment_status: payment_status, subtotal: 500 * quantity, total: 500 * quantity)
    order.reload
  end

  def completed_payment(order, amount: order.total)
    order.payments.create!(provider: "razorpay", payment_reference: "order_race_#{SecureRandom.hex(4)}",
                           gateway_payment_id: "pay_race_#{SecureRandom.hex(4)}", amount: amount, currency: "INR", status: "completed")
  end

  test "two refunds competing for the same balance: only one goes through" do
    payment = completed_payment(order_of(2), amount: 1000)

    results = race { |i| RefundService.process_refund(payment: Payment.find(payment.id), amount: 600, actor: @admin, idempotency_key: "race-#{i}") }

    assert_equal 1, results.count { |r| r.is_a?(Hash) && r[:success] }, results.inspect
    assert_equal 1, payment.refund_operations.count
    assert_equal 600, payment.reload.total_refunded_amount.to_f
  end

  test "the same refund sent twice at once is recorded and debited once" do
    payment = completed_payment(order_of(2), amount: 1000)

    results = race { RefundService.process_refund(payment: Payment.find(payment.id), amount: 300, actor: @admin, idempotency_key: "same-key") }

    # The second is either given the first one's refund, or told it is still in flight (409) and to retry.
    assert(results.all? { |r| r.is_a?(Hash) && (r[:success] || r[:status_code] == :conflict) }, results.inspect)
    assert_equal 1, results.count { |r| r[:success] && !r[:is_reused] }, results.inspect
    assert_equal 1, payment.refund_operations.where(idempotency_key: "same-key").count
    assert_equal 300, payment.reload.total_refunded_amount.to_f
  end

  test "two cancellations at once restore stock and release the coupon once" do
    coupon = Coupon.create!(org_id: @org.id, code: "RACE10", discount_type: "percentage", discount_value: 10, max_redemptions: 5, is_active: true)
    order = order_of(2, status: "pending", payment_status: "unpaid")
    order.create_coupon_redemption!(coupon: coupon, user: @customer, discount_amount: 100, status: "reserved").confirm!
    stock_before = @variant.reload.stock

    results = race { OrderCancellationService.cancel!(Order.find(order.id), actor: @customer, reason: "race") }

    assert_equal [false, true], results.map { |r| r.is_a?(Hash) ? r[:already_cancelled] : r }.sort_by(&:to_s), results.inspect
    assert_equal stock_before + 2, @variant.reload.stock
    assert_equal 0, coupon.reload.redemptions_count
    assert_equal "released", order.reload.coupon_redemption.status
  end

  test "two full returns of the same item at once: only one is accepted" do
    order = order_of(2, status: "delivered")
    order.update_columns(delivered_at: 1.day.ago)
    item = order.order_items.first

    results = race do |i|
      OrderReturnService.request_return!(order: Order.find(order.id), user: @customer, reason: "Defect #{i}",
                                         items_payload: [{ order_item_id: item.id, quantity: 2 }])
    end

    assert_equal 1, results.count { |r| r.is_a?(OrderReturn) }, results.inspect
    assert(results.all? { |r| r.is_a?(OrderReturn) || r.is_a?(OrderReturnService::ReturnError) }, results.inspect)
    assert_equal 2, OrderReturnItem.where(order_item_id: item.id).sum(:quantity)
  end

  test "checkout verification and the capture webhook at once confirm the order once, without deadlock" do
    order = order_of(1, status: "pending", payment_status: "unpaid")
    payment = order.payments.create!(provider: "razorpay", payment_reference: "order_race_v1", amount: order.total, currency: "INR", status: "pending")
    FakeRazorpayGateway.register_payment(id: "pay_race_v1", order_id: "order_race_v1", amount: (order.total * 100).to_i)
    signature = OpenSSL::HMAC.hexdigest("SHA256", FakeRazorpayGateway::KEY_SECRET, "order_race_v1|pay_race_v1")
    webhook = { "event" => "payment.captured", "event_id" => "evt_race_v1",
                "payload" => { "payment" => { "entity" => { "id" => "pay_race_v1", "order_id" => "order_race_v1",
                                                            "amount" => (order.total * 100).to_i, "currency" => "INR", "status" => "captured", } } }, }.to_json

    # Each side holds its first lock for a moment, so taking them in different orders would deadlock.
    results = with_pauses do
      race do |i|
        Thread.current[:pauses] = { /FOR UPDATE/ => 0.2 }
        if i.zero?
          CheckoutVerification.call(payment: Payment.find(payment.id), gateway: RazorpayGateway.for_store(@org), razorpay_order_id: "order_race_v1",
                                    razorpay_payment_id: "pay_race_v1", razorpay_signature: signature)
        else
          RazorpayWebhookProcessor.call(RazorpayWebhookEvent.parse(webhook))
        end
      end
    end

    assert_empty results.grep(Exception), results.inspect
    assert_equal %w[confirmed paid], order.reload.values_at(:status, :payment_status)
    assert_equal "completed", payment.reload.status
    assert_equal 1, order.order_fulfillment_events.where(to_status: "confirmed").count
  end

  test "a payment and the expiry sweep at once leave stock and status consistent" do
    order = order_of(2, status: "pending", payment_status: "unpaid")
    order.update_columns(expires_at: 5.minutes.ago)
    payment = order.payments.create!(provider: "razorpay", payment_reference: "order_race_e1", amount: order.total, currency: "INR", status: "pending")
    stock_after_sale = @variant.reload.stock

    # The sweep pauses after picking its candidates, so the payment lands before it acts on them.
    results = with_pauses do
      race do |i|
        if i.zero?
          locked_order = Order.find(order.id)
          locked_order.with_lock do
            locked_payment = Payment.find(payment.id)
            locked_payment.with_lock { PaymentConfirmation.apply!(order: locked_order, payment: locked_payment, gateway_payment_id: "pay_race_e1") }
          end
        else
          Thread.current[:pauses] = { /FROM "orders" WHERE .*"expires_at"/ => 0.2 }
          ExpireUnpaidOrdersJob.perform_now
        end
      end
    end

    assert_empty results.grep(Exception), results.inspect
    order.reload
    assert_equal "completed", payment.reload.status
    if order.inventory_released?
      # Expired first: the late payment is held for the owner, and the stock went back once.
      assert_equal "payment_requires_review", order.status
      assert_equal stock_after_sale + 2, @variant.reload.stock
    else
      assert_equal %w[confirmed paid], [order.status, order.payment_status]
      assert_equal stock_after_sale, @variant.reload.stock
    end
  end

  test "the same guest cart merged twice at once adds its items once" do
    cart = Cart.create!(user: @customer, org_id: @org.id)
    items = [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }]

    results = race { CartMigrationService.migrate_guest_cart(cart: Cart.find(cart.id), items: items, migration_id: "mig-race") }

    assert(results.all? { |r| r.respond_to?(:success) && r.success }, results.inspect)
    assert_equal 1, results.count(&:is_reused)
    assert_equal 2, cart.cart_items.sum(:quantity)
  end

  test "an email verification link used twice at once verifies once" do
    @customer.update_columns(email_verified_at: nil)
    token = @customer.generate_email_verification_token!

    results = race { User.verify_email_with_token(token) }

    assert_equal [false, true], results.map { |r| r.is_a?(Hash) ? r[:success] : r }.sort_by(&:to_s), results.inspect
    assert @customer.reload.email_verified?
  end

  test "two addresses made default at once leave exactly one default" do
    addresses = 2.times.map do |i|
      Address.create!(user: @customer, full_name: "Addr #{i}", phone_number: "98765432#{10 + i}", address_line_1: "Street #{i}",
                      city: "Mumbai", state: "Maharashtra", postal_code: "40005#{i}", is_default: i.zero?)
    end

    results = race { |i| Address.find(addresses[i].id).make_default! }

    assert_empty results.grep(Exception), results.inspect
    assert_equal 1, @customer.addresses.where(address_type: "shipping", is_default: true).count
  end

  test "reviews approved at once all count in the product's rating" do
    reviews = 4.times.map do |i|
      author = User.create!(email_address: "race-rev-#{i}-#{SecureRandom.hex(3)}@example.com", password: "password123", role: "customer", organization: @org)
      Review.create!(product: @product, user: author, rating: i + 2, body: "Review #{i}", status: "pending")
    end

    # The approvals land 0.1 s apart, and the earlier a recount starts the longer it takes between
    # counting and saving: recounts that overlapped would leave the first, smallest count.
    results = with_pauses do
      race(4) do |i|
        Thread.current[:pauses] = { /UPDATE "reviews"/ => i * 0.1, /SELECT COUNT\(\*\) FROM "reviews"/ => (3 - i) * 0.2 }
        Review.find(reviews[i].id).moderate!("approved", @admin)
      end
    end

    assert_empty results.grep(Exception), results.inspect
    @product.reload
    assert_equal 4, @product.reviews_count
    assert_equal 3.5, @product.average_rating.to_f
  end
end
