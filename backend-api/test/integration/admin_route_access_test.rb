# frozen_string_literal: true

require "test_helper"

# F53: every admin route, and every store-team action on orders, returns and products, refuses
# shoppers. The routes are read from the router, so a new admin controller or action that forgets
# its store-team check fails here without anyone having to add it to a list. Owner-only actions
# (OWNER_ONLY) also refuse staff.
class AdminRouteAccessTest < ActionDispatch::IntegrationTest
  # Actions on these controllers that shoppers (or guests) may use; every other routed action is
  # the store team's and must refuse a customer. A new action has to be put in one group or the
  # other.
  SHOPPER_ACTIONS = {
    "api/v1/orders" => %w[index show create preview lookup cancel return_request invoice credit_note],
    "api/v1/order_returns" => %w[],
    "api/v1/products" => %w[index show autocomplete related facets],
  }.freeze

  # What only the store owner may do; staff are refused. Every routed action that refuses staff is
  # listed, and every listed one refuses them: dropping an owner check, or adding an owner-only
  # action without listing it here, fails "owner-only routes refuse staff".
  OWNER_ONLY = {
    "api/v1/payments" => %w[refund],
    "api/v1/storefronts" => %w[admin_show update publish unpublish attach_branding remove_branding],
    "api/v1/admin/team_members" => %w[index create update destroy resend_invitation],
    "api/v1/admin/activity_events" => %w[index],
    "api/v1/admin/payment_reviews" => %w[index],
    "api/v1/admin/reconciliation_anomalies" => %w[index resolve],
    "api/v1/admin/coupons" => %w[index create update destroy],
    "api/v1/admin/payment_status" => %w[show],
    "api/v1/admin/launch_checklist" => %w[show],
    "api/v1/admin/refunds" => %w[index reconcile mark_failed],
  }.freeze

  def routes_matching
    Rails.application.routes.routes.filter_map do |route|
      path = route.path.spec.to_s.delete_suffix("(.:format)")
      verb = route.verb.to_s
      next if verb.blank? || verb.include?("|")

      yield(path, route) && [verb.downcase.to_sym, path, route.defaults[:controller], route.defaults[:action], route.requirements]
    end
  end

  def fill(path, ids = {}, requirements = {})
    path.gsub(/:(\w+)/) do
      name = Regexp.last_match(1).to_sym
      next "logo" if requirements[name]
      ids.fetch(name, "1").to_s
    end
  end

  def admin_routes = routes_matching { |path, _| path.start_with?("/api/v1/admin/") }

  test "every admin route asks for sign-in" do
    assert_operator admin_routes.size, :>, 40
    admin_routes.each do |verb, path, _controller, _action, requirements|
      send(verb, fill(path, {}, requirements), as: :json)
      assert_equal 401, response.status, "#{verb.upcase} #{path} answered #{response.status} without a token"
    end
  end

  test "every admin route refuses a shopper" do
    headers = auth_headers_for(users(:customer))
    admin_routes.each do |verb, path, _controller, _action, requirements|
      send(verb, fill(path, {}, requirements), headers: headers, as: :json)
      assert_equal 403, response.status, "#{verb.upcase} #{path} answered #{response.status} to a customer"
    end
  end

  test "every store-team action on orders, returns and products refuses a shopper, even on their own order" do
    customer = users(:customer)
    order = Order.create!(user: customer, organization: organizations(:default), shipping_address: { email: "riya@example.com" }.to_json)
    order.update_columns(status: "delivered", payment_status: "paid", delivered_at: 1.day.ago)
    order_return = OrderReturn.create!(order: order, user: customer, organization: order.organization, reason: "Too small", status: "requested",
                                       requested_at: Time.current)
    product = products(:tshirt)
    ids = { id: order.id, product_id: product.id }
    ids_for = {
      "api/v1/orders" => ids,
      "api/v1/order_returns" => { id: order_return.id },
      "api/v1/products" => { id: product.id },
    }
    team_routes = routes_matching { |_, route| SHOPPER_ACTIONS.key?(route.defaults[:controller]) }
                  .reject { |_, _, controller, action| SHOPPER_ACTIONS.fetch(controller).include?(action) }
    assert_operator team_routes.size, :>=, 10

    # CanCanCan builds a new record from its params before authorizing, so the request carries one.
    bodies = { "api/v1/products" => { product: { name: "Probe" } } }
    headers = auth_headers_for(customer)
    team_routes.each do |verb, path, controller, _action, requirements|
      send(verb, fill(path, ids_for.fetch(controller), requirements), params: bodies[controller], headers: headers, as: :json)
      assert_equal 403, response.status, "#{verb.upcase} #{path} answered #{response.status} to a customer"
    end
  end

  test "owner-only routes refuse staff, and every route that refuses staff is owner-only" do
    staff = users(:staff)
    refused = routes_matching { |path, _| path.start_with?("/api/v1/") }.filter_map do |verb, path, controller, action, requirements|
      # A fresh sign-in each time: one of these routes is sign-out.
      send(verb, fill(path, {}, requirements), headers: auth_headers_for(staff), as: :json)
      [controller, action] if response.status == 403
    end

    expected = OWNER_ONLY.flat_map { |controller, actions| actions.map { |action| [controller, action] } }
    assert_equal expected.sort, refused.uniq.sort

    # Owner-only inside an action open to staff: the health check's operational diagnostics.
    get "/api/v1/health", params: { diagnostics: true }, headers: auth_headers_for(staff)
    assert_equal 403, response.status
  end
end
