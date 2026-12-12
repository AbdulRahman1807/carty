# frozen_string_literal: true

require "test_helper"

module Api
  module V1
    class ProductsSearchAndFilterTest < ActionDispatch::IntegrationTest
      setup do
        @org = organizations(:default)

        # Clear existing dynamic products to avoid fixture overlap in specific filter tests
        Product.where.not(id: products(:tshirt).id).destroy_all

        # Categories hierarchy
        @parent_category = categories(:clothing)
        @child_category = Category.create!(
          name: "Hoodies & Sweatshirts",
          parent_id: @parent_category.id,
          org_id: @org.id,
          is_active: true
        )
        @electronics = Category.create!(
          name: "Electronics",
          org_id: @org.id,
          is_active: true
        )

        # Product 1: Classic Tee (from fixture, clothing)
        @product_1 = products(:tshirt) # name: "Classic Tee", price: 29.99, stock: 50

        # Product 2: Premium Merino Wool Hoodie (child category of clothing)
        @product_2 = create_product(
          {
            name: "Premium Merino Wool Hoodie",
            description: "Ultra soft warm winter hoodie made from Australian wool",
            status: "active",
            org_id: @org.id,
            category: @child_category,
            created_at: 2.days.ago,
          },
          [
            { name: "Merino Hoodie - Charcoal / L", sku: "HOOD-CHAR-L", price: 89.99, stock: 15, is_active: true },
            { name: "Merino Hoodie - Navy / M", sku: "HOOD-NAVY-M", price: 94.99, stock: 0, is_active: true },
          ],
          [
            { key: "size", value: "L" },
            { key: "color", value: "Charcoal" },
          ]
        )

        # Product 3: Budget Slim Denim Jeans (clothing, cheap, in stock)
        @product_3 = create_product(
          {
            name: "Budget Slim Denim Jeans",
            description: "Everyday stretch denim jeans in deep blue wash",
            status: "active",
            org_id: @org.id,
            category: @parent_category,
            created_at: 1.day.ago,
          },
          [
            { name: "Slim Denim - 32x32 Blue", sku: "JEANS-32-BLU", price: 19.99, stock: 25, is_active: true },
          ],
          [
            { key: "size", value: "32" },
            { key: "color", value: "Blue" },
          ]
        )

        # Product 4: Noise Cancelling Headphones (electronics, expensive, out of stock)
        @product_4 = create_product(
          {
            name: "Wireless Noise Cancelling Headphones",
            description: "Over-ear bluetooth studio headphones with active cancellation",
            status: "active",
            org_id: @org.id,
            category: @electronics,
            created_at: 3.days.ago,
          },
          [
            { name: "Headphones - Matte Black", sku: "AUDIO-NC-BLK", price: 249.99, stock: 0, is_active: true },
          ],
          [
            { key: "color", value: "Black" },
          ]
        )

        # Product 5: Inactive product (should NOT be visible to public)
        @inactive_product = create_product(
          {
            name: "Discontinued Vintage Jacket",
            description: "Old style jacket no longer in production",
            status: "inactive",
            org_id: @org.id,
            category: @parent_category,
            created_at: 4.days.ago,
          },
          [
            { name: "Vintage Jacket - S", sku: "JACKET-VNT-S", price: 45.00, stock: 5, is_active: true },
          ]
        )
      end

      # ==========================================
      # 1. Base Endpoint and Response Contracts
      # ==========================================

      test "index lists active products with standard response structure" do
        get api_v1_products_url

        assert_response :success
        body = response.parsed_body

        assert body["success"]
        assert_equal "Operation successful", body["message"]
        assert body["data"].key?("data")
        assert body["data"].key?("meta")

        meta = body["data"]["meta"]
        assert_equal 1, meta["current_page"]
        assert_equal 10, meta["per_page"]
        assert meta["total_count"] >= 4

        returned_ids = body["data"]["data"].pluck("id")
        assert_includes returned_ids, @product_1.id
        assert_includes returned_ids, @product_2.id
        assert_includes returned_ids, @product_3.id
        assert_includes returned_ids, @product_4.id
        assert_not_includes returned_ids, @inactive_product.id
      end

      # ==========================================
      # 2. Search by Name and Description
      # ==========================================

      test "filters by search term in product name" do
        get api_v1_products_url, params: { search: "Merino" }

        assert_response :success
        body = response.parsed_body
        items = body["data"]["data"]

        assert_equal 1, items.size
        assert_equal @product_2.id, items.first["id"]
      end

      test "filters by search term in product description" do
        get api_v1_products_url, params: { q: "studio headphones" }

        assert_response :success
        body = response.parsed_body
        items = body["data"]["data"]

        assert_equal 1, items.size
        assert_equal @product_4.id, items.first["id"]
      end

      test "search is case insensitive and ignores surrounding whitespace" do
        get api_v1_products_url, params: { search: "   hOODie   " }

        assert_response :success
        body = response.parsed_body
        items = body["data"]["data"]

        assert_equal 1, items.size
        assert_equal @product_2.id, items.first["id"]
      end

      test "empty search returns 0 items cleanly" do
        get api_v1_products_url, params: { search: "NonExistentBrandXYZ" }

        assert_response :success
        body = response.parsed_body
        assert_equal 0, body["data"]["data"].size
        assert_equal 0, body["data"]["meta"]["total_count"]
      end

      # ==========================================
      # 3. Category Filtering
      # ==========================================

      test "filters by specific category id" do
        get api_v1_products_url, params: { category_id: @electronics.id }

        assert_response :success
        body = response.parsed_body
        items = body["data"]["data"]

        assert_equal 1, items.size
        assert_equal @product_4.id, items.first["id"]
      end

      test "parent category filter includes products from subcategories" do
        get api_v1_products_url, params: { category_id: @parent_category.id }

        assert_response :success
        body = response.parsed_body
        returned_ids = body["data"]["data"].pluck("id")

        assert_includes returned_ids, @product_1.id
        assert_includes returned_ids, @product_2.id
        assert_includes returned_ids, @product_3.id
        assert_not_includes returned_ids, @product_4.id
      end

      test "filters by comma-separated category ids" do
        get api_v1_products_url, params: { category_id: "#{@electronics.id},#{@child_category.id}" }

        assert_response :success
        body = response.parsed_body
        returned_ids = body["data"]["data"].pluck("id")

        assert_includes returned_ids, @product_2.id
        assert_includes returned_ids, @product_4.id
        assert_not_includes returned_ids, @product_1.id
      end

      # ==========================================
      # 4. Price Filtering (Variant-level Pricing)
      # ==========================================

      test "filters by min_price" do
        get api_v1_products_url, params: { min_price: "50" }

        assert_response :success
        body = response.parsed_body
        returned_ids = body["data"]["data"].pluck("id")

        assert_includes returned_ids, @product_2.id # 89.99
        assert_includes returned_ids, @product_4.id # 249.99
        assert_not_includes returned_ids, @product_1.id # 29.99
        assert_not_includes returned_ids, @product_3.id # 19.99
      end

      test "filters by max_price" do
        get api_v1_products_url, params: { max_price: "30" }

        assert_response :success
        body = response.parsed_body
        returned_ids = body["data"]["data"].pluck("id")

        assert_includes returned_ids, @product_1.id # 29.99
        assert_includes returned_ids, @product_3.id # 19.99
        assert_not_includes returned_ids, @product_2.id # 89.99
        assert_not_includes returned_ids, @product_4.id # 249.99
      end

      test "filters by price range (min_price and max_price)" do
        get api_v1_products_url, params: { min_price: "25", max_price: "90" }

        assert_response :success
        body = response.parsed_body
        returned_ids = body["data"]["data"].pluck("id")

        assert_includes returned_ids, @product_1.id # 29.99
        assert_includes returned_ids, @product_2.id # 89.99
        assert_not_includes returned_ids, @product_3.id # 19.99
        assert_not_includes returned_ids, @product_4.id # 249.99
      end

      test "price filter ignores inactive variants" do
        # Add an inactive variant at 500.00 to product 3.
        @product_3.variants.create!(
          name: "Test Inactive Variant",
          sku: "INACTIVE-EXPENSIVE",
          price: 500.00,
          stock: 10,
          is_active: false
        )

        get api_v1_products_url, params: { min_price: "400" }

        assert_response :success
        body = response.parsed_body
        returned_ids = body["data"]["data"].pluck("id")

        assert_not_includes returned_ids, @product_3.id
      end

      # ==========================================
      # 6. Availability / In-Stock Filtering
      # ==========================================

      test "filters by in_stock = true" do
        get api_v1_products_url, params: { in_stock: "true" }

        assert_response :success
        body = response.parsed_body
        returned_ids = body["data"]["data"].pluck("id")

        assert_includes returned_ids, @product_1.id # stock 50
        assert_includes returned_ids, @product_2.id # variant 1 stock 15
        assert_includes returned_ids, @product_3.id # stock 25
        assert_not_includes returned_ids, @product_4.id # stock 0
      end

      test "filters by in_stock = false (out of stock)" do
        get api_v1_products_url, params: { in_stock: "false" }

        assert_response :success
        body = response.parsed_body
        returned_ids = body["data"]["data"].pluck("id")

        assert_includes returned_ids, @product_4.id # all variants stock 0
        assert_not_includes returned_ids, @product_1.id
        assert_not_includes returned_ids, @product_2.id
      end

      # ==========================================
      # 7. Multiple Simultaneous Filters
      # ==========================================

      test "combines search, category, price range, and in_stock filters" do
        get api_v1_products_url, params: {
          search: "Denim",
          category_id: @parent_category.id,
          min_price: "10",
          max_price: "50",
          in_stock: "true",
        }

        assert_response :success
        body = response.parsed_body
        items = body["data"]["data"]

        assert_equal 1, items.size
        assert_equal @product_3.id, items.first["id"]
      end

      test "combines filters that result in no matching products" do
        get api_v1_products_url, params: {
          search: "Headphones",
          category_id: @electronics.id,
          in_stock: "true", # Headphones are stock 0
        }

        assert_response :success
        body = response.parsed_body
        assert_equal 0, body["data"]["data"].size
      end

      # ==========================================
      # 8. Sorting Options
      # ==========================================

      test "sorts by price_asc (lowest active variant price first)" do
        get api_v1_products_url, params: { sort: "price_asc" }

        assert_response :success
        body = response.parsed_body
        items = body["data"]["data"]
        ids = items.pluck("id")

        # Expected price order: product3 (19.99), product1 (29.99), product2 (89.99), product4 (249.99)
        assert_equal @product_3.id, ids[0]
        assert_equal @product_1.id, ids[1]
        assert_equal @product_2.id, ids[2]
        assert_equal @product_4.id, ids[3]
      end

      test "sorts by price_desc (highest active variant price first)" do
        get api_v1_products_url, params: { sort: "price_desc" }

        assert_response :success
        body = response.parsed_body
        items = body["data"]["data"]
        ids = items.pluck("id")

        # Expected price order desc: product4 (249.99), product2 (94.99), product1 (29.99), product3 (19.99)
        assert_equal @product_4.id, ids[0]
        assert_equal @product_2.id, ids[1]
        assert_equal @product_1.id, ids[2]
        assert_equal @product_3.id, ids[3]
      end

      # Without Typesense (or while it's backing off) search runs in Postgres; the shopper's sort
      # must still decide the order, and only an unsorted search comes back best match first.
      test "a search sorted by price comes back in price order, an unsorted one best match first" do
        make = lambda do |name, price|
          create_product({ name: name, status: "active", org_id: @org.id, category: @parent_category },
                         [{ name: "#{name} M", sku: "SR-#{SecureRandom.hex(3)}", price: price, stock: 5 }])
        end
        exact = make.call("Kurta", 900)
        prefix = make.call("Kurta Set", 500)
        inside = make.call("Cotton Kurta Pyjama", 300)
        assert_nil ProductSearchIndex.search_ids("kurta", org_id: @org.id), "Typesense answered: this checks the Postgres search"

        ids_for = lambda do |params|
          get api_v1_products_url, params: { search: "kurta" }.merge(params)
          assert_response :success
          response.parsed_body.dig("data", "data").pluck("id")
        end

        assert_equal [inside.id, prefix.id, exact.id], ids_for.call(sort: "price_asc")
        assert_equal [exact.id, prefix.id, inside.id], ids_for.call(sort: "price_desc")
        assert_equal [exact.id, prefix.id, inside.id], ids_for.call({})
      end

      test "sorts by newest with deterministic id tie-breaker" do
        get api_v1_products_url, params: { sort: "newest" }

        assert_response :success
        body = response.parsed_body
        items = body["data"]["data"]
        ids = items.pluck("id")

        assert_equal @product_1.id, ids[0]
        assert_equal @product_3.id, ids[1]
        assert_equal @product_2.id, ids[2]
        assert_equal @product_4.id, ids[3]
      end

      test "sorts by name_asc and name_desc" do
        get api_v1_products_url, params: { sort: "name_asc" }

        assert_response :success
        body = response.parsed_body
        names = body["data"]["data"].pluck("name")
        assert_equal names, names.sort

        get api_v1_products_url, params: { sort: "name_desc" }

        assert_response :success
        body = response.parsed_body
        names_desc = body["data"]["data"].pluck("name")
        assert_equal names_desc, names.sort.reverse
      end

      test "unsupported sort option safely defaults to newest" do
        get api_v1_products_url, params: { sort: "popularity" }

        assert_response :success
        body = response.parsed_body
        assert body["success"]

        ids = body["data"]["data"].pluck("id")
        assert_equal @product_1.id, ids.first
      end

      # ==========================================
      # 9. Pagination Boundaries and Validation
      # ==========================================

      test "paginates results accurately with page and per_page" do
        get api_v1_products_url, params: { page: 1, per_page: 2 }

        assert_response :success
        body = response.parsed_body
        assert_equal 2, body["data"]["data"].size
        assert_equal 1, body["data"]["meta"]["current_page"]
        assert_equal 2, body["data"]["meta"]["per_page"]
        assert_equal 2, body["data"]["meta"]["total_pages"]
        assert_equal 4, body["data"]["meta"]["total_count"]
      end

      test "page past total pages returns empty items array with valid meta" do
        get api_v1_products_url, params: { page: 999, per_page: 10 }

        assert_response :success
        body = response.parsed_body
        assert_equal 0, body["data"]["data"].size
        assert_equal 999, body["data"]["meta"]["current_page"]
        assert_equal 4, body["data"]["meta"]["total_count"]
      end

      test "caps per_page at 100 to prevent DOS" do
        get api_v1_products_url, params: { per_page: 5000 }

        assert_response :success
        body = response.parsed_body
        assert_equal 100, body["data"]["meta"]["per_page"]
      end

      test "invalid or negative pagination params default safely" do
        get api_v1_products_url, params: { page: "-3", per_page: "invalid" }

        assert_response :success
        body = response.parsed_body
        assert_equal 1, body["data"]["meta"]["current_page"]
        assert_equal 10, body["data"]["meta"]["per_page"]
      end

      # ==========================================
      # 10. Robustness & SQL Injection Resistance
      # ==========================================

      test "handles malicious SQL injection strings in query parameters safely" do
        malicious_inputs = [
          "'; DROP TABLE products; --",
          "1' OR '1'='1",
          "admin' --",
          "UNION SELECT 1, 2, 3--",
        ]

        malicious_inputs.each do |payload|
          get api_v1_products_url, params: {
            search: payload,
            sort: payload,
            min_price: payload,
            max_price: payload,
            category_id: payload,
            size: payload,
            color: payload,
          }

          assert_response :success
          body = response.parsed_body
          assert body["success"]
        end

        assert Product.count >= 4
      end

      # ==========================================
      # 11. Autocomplete Endpoint
      # ==========================================

      test "autocomplete returns lightweight product suggestions" do
        get autocomplete_api_v1_products_url, params: { q: "Hood" }

        assert_response :success
        body = response.parsed_body

        assert body["success"]
        suggestions = body["data"]
        assert_equal 1, suggestions.size

        first = suggestions.first
        assert_equal @product_2.id, first["id"]
        assert_equal "Premium Merino Wool Hoodie", first["name"]
        assert_equal @child_category.id, first["category_id"]
        assert_equal "Hoodies & Sweatshirts", first["category_name"]
        assert_equal "89.99", first["min_price"]
      end

      test "autocomplete returns empty list when query is shorter than 2 chars" do
        get autocomplete_api_v1_products_url, params: { q: "H" }

        assert_response :success
        body = response.parsed_body
        assert_equal [], body["data"]
      end

      test "autocomplete respects limit parameter" do
        get autocomplete_api_v1_products_url, params: { q: "e", limit: 2 }

        assert_response :success
        body = response.parsed_body
        assert body["data"].size <= 2
      end

      private

      def create_product(attrs, variants, attributes = [])
        product = Product.new(attrs)
        variants.each { |v| product.variants.build(v) }
        attributes.each { |a| product.product_attributes.build(a) }
        product.save!
        product
      end

      # Field filters and ratings ----------------------------------------------------------------

      def pick_list(label, choices, **attrs)
        ProductField.create!({ organization: @org, label: label, kind: "pick_list", choices: choices,
                               filterable: true, all_products: true, }.merge(attrs))
      end

      def branded(name, brand, price: 10, average_rating: 0, values: {})
        product = create_product({ name: name, status: "active", org_id: @org.id, category: @parent_category },
                                 [{ name: "#{name} M", sku: "BR-#{SecureRandom.hex(3)}", price: price, stock: 5 }])
        { brand_field => brand }.merge(values).each { |field, value| product.product_attributes.create!(product_field: field, value: value) }
        product.update_columns(average_rating: average_rating, reviews_count: average_rating.positive? ? 3 : 0)
        product
      end

      def brand_field
        @brand_field ||= pick_list("Brand", ["Acme", "Zed", "Smith, Jones & Co"])
      end

      def listed_ids(query)
        get "/api/v1/products?#{query}", as: :json
        assert_response :success
        response.parsed_body.dig("data", "data").pluck("id").sort
      end

      def facets(query = "")
        get "/api/v1/products/facets?#{query}", as: :json
        assert_response :success
        response.parsed_body.dig("data", "fields").to_h do |field|
          [field["key"], field["values"].map { |value| [value["value"], value["count"]] }]
        end
      end

      test "filters by a field's values, ignoring case, using only the field's own values" do
        acme = branded("Acme shirt", "Acme")
        zed = branded("Zed shirt", "Zed")
        # Neither a variant called "Acme" nor an ordinary specification is the field's value.
        create_product({ name: "Decoy", status: "active", org_id: @org.id, category: @parent_category },
                       [{ name: "Acme", sku: "BR-DECOY", price: 10, stock: 5 }], [{ key: "Brand", value: "Acme" }])

        assert_equal [acme.id], listed_ids("spec[brand][]=acme")
        assert_equal [acme.id, zed.id].sort, listed_ids("spec[brand][]=ACME&spec[brand][]=zed")
      end

      test "a value with a comma in it is one value" do
        joint = branded("Joint", "Smith, Jones & Co")
        branded("Other", "Zed")

        assert_equal [joint.id], listed_ids({ spec: { brand: ["Smith, Jones & Co"] } }.to_query)
      end

      test "renaming a field doesn't stop its filter, which goes by the field's key" do
        acme = branded("Acme shirt", "Acme")
        branded("Zed shirt", "Zed")
        brand_field.update!(label: "Maker")

        assert_equal [acme.id], listed_ids("spec[brand][]=Acme")
      end

      test "filters on two fields are both required" do
        fit = pick_list("Fit", ["Slim", "Regular"])
        both = branded("Acme slim", "Acme", values: { fit => "Slim" })
        branded("Acme regular", "Acme", values: { fit => "Regular" })
        branded("Zed slim", "Zed", values: { fit => "Slim" })

        assert_equal [both.id], listed_ids("spec[brand][]=Acme&spec[fit][]=Slim")
      end

      test "another store's field of the same key plays no part" do
        acme = branded("Acme shirt", "Acme")
        other = Organization.create!(name: "Other Store", slug: "other-store-filters")
        pick_list("Brand", ["Acme"], organization: other)

        assert_equal [acme.id], listed_ids("spec[brand][]=Acme")
        assert_equal ["brand"], facets.keys
      end

      test "a parameter that names no shopper filter is ignored" do
        branded("Acme shirt", "Acme")
        hidden = pick_list("Supplier", ["North"], filterable: false)
        everything = listed_ids("")

        assert_equal everything, listed_ids("spec[unknown][]=x")
        assert_equal everything, listed_ids("spec[#{hidden.key}][]=North")
        assert_equal everything, listed_ids("spec=brand")
        assert_equal everything, listed_ids("spec[brand][x]=Acme")
      end

      test "facets give each shopper filter's values and counts among the other filters' results" do
        fit = pick_list("Fit", ["Slim", "Regular", "Loose"])
        branded("A1", "Acme", price: 10, values: { fit => "Slim" })
        branded("A2", "Acme", price: 900, values: { fit => "Regular" })
        branded("Z1", "Zed", price: 10, values: { fit => "Regular" })
        pick_list("Supplier", ["North"], filterable: false)
        ProductField.create!(organization: Organization.create!(name: "Other Store", slug: "other-store-facets"), label: "Theirs", kind: "pick_list", choices: ["x"], filterable: true)

        # Fields in the store's order, values in the field's; a value nothing has isn't offered.
        all = facets
        assert_equal ["fit", "brand"], all.keys
        assert_equal [["Slim", 1], ["Regular", 2]], all["fit"]
        assert_equal [["Acme", 2], ["Zed", 1]], all["brand"]

        picked = facets("max_price=100&spec[brand][]=zed")
        assert_equal [["Acme", 1], ["Zed", 1]], picked["brand"], "the price filter narrows the counts; a field's own pick doesn't"
        assert_equal [["Regular", 1]], picked["fit"], "another field's pick does"
      end

      test "a picked value stays in the facets when nothing else is left, so it can be unticked" do
        branded("A1", "Acme", price: 900)

        assert_equal({ "brand" => [["Zed", 0]] }, facets("max_price=100&spec[brand][]=Zed"))
        assert_equal({}, facets("max_price=100"))
      end

      test "min_rating keeps products rated at that average or better" do
        high = branded("High", "Acme", average_rating: 4.6)
        branded("Mid", "Acme", average_rating: 3.2)
        branded("Unrated", "Acme")

        get "/api/v1/products?min_rating=4", as: :json

        assert_equal [high.id], response.parsed_body.dig("data", "data").pluck("id")
      end

      test "sort=rating puts the best average first, then the most reviewed, and unrated last" do
        rated = create_product({ name: "Rated high", status: "active", org_id: @org.id, category: @parent_category },
                               [{ name: "Rated high M", sku: "RATE-1", price: 10, stock: 5 }])
        busy = create_product({ name: "Rated high busy", status: "active", org_id: @org.id, category: @parent_category },
                              [{ name: "Rated high busy M", sku: "RATE-2", price: 10, stock: 5 }])
        rated.update_columns(average_rating: 4.5, reviews_count: 2)
        busy.update_columns(average_rating: 4.5, reviews_count: 9)
        @product_1.update_columns(average_rating: 0, reviews_count: 0)

        get "/api/v1/products?sort=rating", as: :json

        assert_response :success
        ids = response.parsed_body.dig("data", "data").pluck("id")
        assert_equal [busy.id, rated.id], ids.first(2)
        assert_operator ids.index(@product_1.id), :>, 1
      end
    end
  end
end
