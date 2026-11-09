require "test_helper"

# A5: every list endpoint caps page size, so nobody can pull an entire table in one request.
class PaginationCapsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin)
    @product = products(:tshirt)
  end

  def per_page_from(body)
    body.dig("data", "meta", "per_page") || body.dig("meta", "per_page") || body.dig("data", "pagination", "per_page") ||
      body.dig("pagination", "per_page")
  end

  test "public product reviews cap per_page at #{Paginatable::MAX_PER_PAGE}" do
    get "/api/v1/products/#{@product.id}/reviews", params: { per_page: 100_000 }
    assert_response :success
    assert_equal Paginatable::MAX_PER_PAGE, per_page_from(response.parsed_body)
  end

  test "admin lists cap per_page and fall back to the default for nonsense values" do
    headers = auth_headers_for(@admin)
    %w[/api/v1/orders /api/v1/users /api/v1/categories /api/v1/reviews /api/v1/order_returns].each do |path|
      get path, params: { per_page: 100_000 }, headers: headers
      assert_response :success, "#{path}: #{response.body.truncate(200)}"
      assert_equal Paginatable::MAX_PER_PAGE, per_page_from(response.parsed_body), "#{path} must cap per_page"

      get path, params: { per_page: -5 }, headers: headers
      assert_equal Paginatable::DEFAULT_PER_PAGE, per_page_from(response.parsed_body), "#{path} must fall back to the default"
    end
  end
end
