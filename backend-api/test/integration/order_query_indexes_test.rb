require "test_helper"

# The order queries that run all the time must be answered from an index, not by reading and
# sorting the whole orders table: the admin order list, the 5-minute expiry sweep and the
# best-selling product sort.
#
# Each query is captured as the code sends it (SQL with $n placeholders under prepared
# statements, as in production) and planned the way Postgres plans a statement it runs over and
# over: a generic plan, which knows none of the values. Sequential scans are switched off so the
# planner shows which index it would use on a large table rather than reading this small one.
#
# The store gets a few years of orders and fresh statistics first. Otherwise the plan depends on
# what the test database last knew about an almost empty table: once autovacuum has analyzed it
# as empty, the planner reads every order through the primary key and these checks mean nothing.
class OrderQueryIndexesTest < ActionDispatch::IntegrationTest
  ORDER_HISTORY = 5_000 # one every 6 hours: about 3.4 years, ~360 of them in the last 90 days

  setup do
    connection = ActiveRecord::Base.connection
    connection.execute(<<~SQL.squish)
      INSERT INTO orders (org_id, user_id, order_number, status, payment_status, expires_at, created_at, updated_at)
      SELECT #{organizations(:default).id}, #{users(:customer).id}, 'ORD-HISTORY-' || n,
             (ARRAY['pending', 'confirmed', 'shipped', 'delivered', 'cancelled'])[1 + n % 5],
             (ARRAY['unpaid', 'paid', 'paid', 'refunded', 'partially_refunded'])[1 + n % 5],
             CASE WHEN n % 5 = 0 THEN now() - interval '6 hours' * n + interval '3 days' END,
             now() - interval '6 hours' * n, now() - interval '6 hours' * n
      FROM generate_series(1, #{ORDER_HISTORY}) AS n
    SQL
    connection.execute(<<~SQL.squish)
      INSERT INTO order_items (order_id, product_id, price, quantity, created_at, updated_at)
      SELECT id, #{products(:tshirt).id}, 100, 1 + id % 3, created_at, created_at
      FROM orders WHERE order_number LIKE 'ORD-HISTORY-%'
    SQL
    connection.execute("ANALYZE orders, order_items")
  end

  # The queries against orders that `block` sends, as [sql, values].
  def queries_sent(matching)
    sent = []
    capture = lambda do |*, payload|
      next unless payload[:sql].match?(matching)

      values = payload[:type_casted_binds]
      values = values.call if values.respond_to?(:call)
      sent << [payload[:sql], values]
    end
    ActiveSupport::Notifications.subscribed(capture, "sql.active_record") { yield }
    assert_not_empty sent, "no query matched #{matching.inspect}"
    sent
  end

  def generic_plan(sql, values)
    connection = ActiveRecord::Base.connection
    connection.transaction(requires_new: true) do
      connection.execute("SET LOCAL plan_cache_mode = force_generic_plan")
      connection.execute("SET LOCAL enable_seqscan = off")
      connection.execute("PREPARE index_probe AS #{sql}")
      arguments = values.map { |value| connection.quote(value) }
      execute = arguments.any? ? "EXECUTE index_probe(#{arguments.join(', ')})" : "EXECUTE index_probe"
      connection.select_values("EXPLAIN #{execute}").join("\n")
    ensure
      connection.execute("DEALLOCATE index_probe")
    end
  end

  test "the admin order list reads the newest orders from an index, without sorting the table" do
    sql, values = queries_sent(/FROM "orders".*ORDER BY "orders"\."created_at" DESC.*LIMIT/m) do
      get "/api/v1/orders", params: { page: 1, per_page: 10 }, headers: auth_headers_for(users(:staff))
    end.first

    plan = generic_plan(sql, values)
    assert_includes plan, "index_orders_on_org_id_and_created_at", plan
    assert_no_match(/Sort/, plan)
  end

  test "the expiry sweep finds overdue unpaid orders from an index, oldest first, without sorting" do
    sql, values = queries_sent(/FROM "orders".*ORDER BY "orders"\."expires_at"/m) { ExpireUnpaidOrdersJob.perform_now }.first

    plan = generic_plan(sql, values)
    assert_includes plan, "index_orders_on_status_and_payment_status_and_expires_at", plan
    assert_no_match(/Sort/, plan)
  end

  test "the best-selling sort finds the last 90 days of paid orders from an index" do
    sql, values = queries_sent(/units_sold/) do
      ProductSearchQuery.new(Product.all, { sort: "best_selling" }, current_store: organizations(:default)).call.to_a
    end.first

    plan = generic_plan(sql, values)
    assert_includes plan, "index_orders_on_payment_status_and_created_at", plan
  end
end
