require "test_helper"

module Api
  module V1
    class CategoriesControllerTest < ActionDispatch::IntegrationTest
      setup do
        @category = categories(:clothing)
      end

      test "index lists active categories without authentication" do
        get api_v1_categories_url, as: :json

        assert_response :success
        json_response = response.parsed_body
        assert json_response.is_a?(Hash) || json_response.is_a?(Array)
      end

      test "show category by id without authentication" do
        get api_v1_category_url(@category), as: :json

        assert_response :success
      end

      # Deleting a category never deletes products: one that still has products or subcategories
      # is refused until they are moved or deleted.
      def new_category(name = "Hats", parent: nil)
        Category.create!(name: "#{name} #{SecureRandom.hex(3)}", organization: organizations(:default), parent: parent)
      end

      def new_product(category)
        Product.create!(name: "Cap #{SecureRandom.hex(3)}", organization: organizations(:default), category: category, status: "active",
                        variants_attributes: [{ name: "One size", sku: "CAP-#{SecureRandom.hex(4)}", price: 10, stock: 1 }])
      end

      def delete_category(category)
        delete api_v1_category_url(category), headers: auth_headers_for(users(:staff)), as: :json
      end

      # The delete guard reads the product count kept on the category.
      test "the fixture category, which has a product, is not deleted" do
        delete_category(@category)
        assert_response :unprocessable_entity
        assert Category.exists?(@category.id)
      end

      test "a category with products is not deleted, and neither are its products" do
        category = new_category
        product = new_product(category)

        delete_category(category)

        assert_response :unprocessable_entity
        assert_match(/products/, response.parsed_body["error"])
        assert Category.exists?(category.id)
        assert Product.exists?(product.id)
      end

      test "a category with a subcategory is not deleted, even when only the subcategory has products" do
        category = new_category
        child = new_category("Caps", parent: category)
        product = new_product(child)

        delete_category(category)

        assert_response :unprocessable_entity
        assert_equal "Cannot delete record because dependent subcategories exist", response.parsed_body["error"]
        assert Category.exists?(category.id)
        assert Category.exists?(child.id)
        assert Product.exists?(product.id)
      end

      test "a category with an ordered product is refused with a reason" do
        category = new_category
        product = new_product(category)
        order = Order.create!(user: users(:customer), organization: organizations(:default), shipping_address: { email: "a@example.com" }.to_json)
        OrderItem.create!(order: order, product: product, product_variant: product.variants.first, quantity: 1, price: 10)

        delete_category(category)

        assert_response :unprocessable_entity
        assert_match(/products/, response.parsed_body["error"])
        assert Product.exists?(product.id)
      end

      test "a category a coupon is limited to is not deleted, and the coupon keeps it" do
        category = new_category
        coupon = Coupon.create!(organization: organizations(:default), code: "CAPS10", discount_type: "percentage",
                                discount_value: 10, category: category)

        delete_category(category)

        assert_response :unprocessable_entity
        assert_equal "Cannot delete record because dependent coupons exist", response.parsed_body["error"]
        assert_equal category.id, coupon.reload.category_id
      end

      test "an empty category is deleted" do
        category = new_category

        delete_category(category)

        assert_response :success
        assert_not Category.exists?(category.id)
      end

      # Moving a category: never under itself or anything under it, and back to the top level.
      def move(category, parent_id)
        # As the admin form sends it: multipart, with an empty parent for the top level.
        patch api_v1_category_url(category), params: { category: { parent_id: parent_id } }, headers: auth_headers_for(users(:staff))
      end

      test "a category can't be put under itself or anything under it" do
        top = new_category("Clothing")
        child = new_category("Shirts", parent: top)
        grandchild = new_category("Linen", parent: child)

        [top, child, grandchild].each do |parent|
          move(top, parent.id)

          assert_response :unprocessable_entity
          assert_match(/can't be this category or one of its subcategories/, response.parsed_body["error"])
          assert_nil top.reload.parent_id
        end
      end

      test "a category moves under another tree, and back to the top level" do
        top = new_category("Clothing")
        child = new_category("Shirts", parent: top)
        other = new_category("Sale")

        move(child, other.id)
        assert_response :success
        assert_equal other.id, child.reload.parent_id

        move(child, "")
        assert_response :success
        assert_nil child.reload.parent_id
      end

      # Each category's product count is kept on the category (a counter cache), so a list of
      # categories, or of products with their category, reads no count per row.
      test "the product count is read from the category, and follows products as they are added, moved and deleted" do
        hats = new_category("Hats")
        caps = new_category("Caps")
        first = new_product(hats)
        new_product(hats)

        counts = -> { response.parsed_body.dig("data", "data").to_h { |category| [category["id"], category["products_count"]] } }
        per_category = /FROM "products" WHERE "products"\."category_id"/
        headers = auth_headers_for(users(:staff))
        assert_no_queries_match(per_category) { get api_v1_categories_url, headers: headers, as: :json }
        assert_equal [2, 0], counts.call.values_at(hats.id, caps.id)

        first.update!(category: caps)
        get api_v1_categories_url, headers: headers, as: :json
        assert_equal [1, 1], counts.call.values_at(hats.id, caps.id)

        first.destroy!
        assert_equal [1, 0], [hats.reload.products_count, caps.reload.products_count]

        assert_no_queries_match(per_category) { get api_v1_products_url, headers: headers, as: :json }
        assert_equal 1, response.parsed_body.dig("data", "data").find { |product| product.dig("category", "id") == hats.id }&.dig("category", "products_count")
      end
    end
  end
end
