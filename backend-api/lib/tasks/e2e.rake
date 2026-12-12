# frozen_string_literal: true

# Data for the browser tests in web-app/e2e (Playwright). They load the schema into their own
# database, run this, and start the API against it. Test environment only: it creates an account
# with a published password.
namespace :e2e do
  desc "Seed the published store, a product, a customer, the owner and a coupon for the browser tests"
  task seed: :environment do
    abort "e2e:seed runs only with RAILS_ENV=test" unless Rails.env.test?

    store = Organization.provision!
    store.update!(
      status: "published",
      business_settings: store.business_settings.merge("gst_state" => "Maharashtra", "cod_enabled" => true)
    )

    category = Category.find_or_create_by!(organization: store, slug: "e2e-clothing") do |c|
      c.name = "E2E Clothing"
      c.is_active = true
    end
    product = Product.find_by(organization: store, slug: "e2e-tee") ||
              Product.create!(organization: store, slug: "e2e-tee", name: "E2E Tee", description: "A plain cotton tee.",
                              status: "active", category: category,
                              variants_attributes: [{ name: "Medium", sku: "E2E-TEE-M", price: 500, stock: 10_000, is_active: true }])

    # A second product in the same category: what "You may also like" offers on the tee's page. Chosen
    # by colour and size, with one pair sold out.
    Product.find_by(organization: store, slug: "e2e-jacket") ||
      Product.create!(organization: store, slug: "e2e-jacket", name: "E2E Jacket", description: "A light jacket.",
                      status: "active", category: category, option_names: %w[Colour Size],
                      variants_attributes: [
                        { name: "Black / M", sku: "E2E-JKT-BM", price: 1500, stock: 10_000, is_active: true },
                        { name: "Black / L", sku: "E2E-JKT-BL", price: 1500, stock: 10_000, is_active: true },
                        { name: "Navy / M", sku: "E2E-JKT-NM", price: 1600, stock: 10_000, is_active: true },
                        { name: "Navy / L", sku: "E2E-JKT-NL", price: 1600, stock: 0, is_active: true },
                      ])

    # A product that is sold out in its only size: "Email me when it's back" is for this. (A sold-out
    # colour and size pair can't be picked on the page, so it never gets there.)
    Product.find_by(organization: store, slug: "e2e-cap") ||
      Product.create!(organization: store, slug: "e2e-cap", name: "E2E Cap", description: "A cotton cap.",
                      status: "active", category: category,
                      variants_attributes: [{ name: "One size", sku: "E2E-CAP-OS", price: 300, stock: 0, is_active: true }])

    # A shopper filter with a value on two products. (A database loaded from the schema has none:
    # only migrating an existing store makes its Brand field.)
    brand = ProductField.find_by(organization: store, label: "Brand") ||
            ProductField.create!(organization: store, label: "Brand", kind: "pick_list", choices: %w[Acme Zed],
                                 filterable: true, all_products: true)
    { product => "Acme", Product.find_by!(organization: store, slug: "e2e-jacket") => "Zed" }.each do |branded, value|
      branded.product_attributes.find_or_create_by!(product_field: brand) { |row| row.value = value }
    end

    # Two other shoppers' published reviews of the tee, for sorting, reporting and replying.
    [["e2e.reviewer.one@example.com", "Rhea Verma", 5, "Great fit", "Fits well and the cotton is soft."],
     ["e2e.reviewer.two@example.com", "Sam Iyer", 2, "Shrank", "Shrank after the first wash."],].each do |email, name, rating, title, body|
      reviewer = User.find_or_create_by!(organization: store, email_address: email) do |u|
        u.name = name
        u.role = :customer
        u.password = "e2e-password-123"
        u.email_verified_at = Time.current
      end
      Review.find_or_create_by!(product: product, user: reviewer) do |r|
        r.rating = rating
        r.title = title
        r.body = body
        r.status = "approved"
      end
    end

    User.find_or_create_by!(organization: store, email_address: "e2e.customer@example.com") do |u|
      u.name = "E2E Customer"
      u.role = :customer
      u.password = "e2e-password-123"
      u.email_verified_at = Time.current
    end

    User.find_or_create_by!(organization: store, email_address: "e2e.owner@example.com") do |u|
      u.name = "E2E Owner"
      u.role = :owner
      u.password = "e2e-owner-password-123"
      u.email_verified_at = Time.current
    end

    Coupon.find_or_create_by!(organization: store, code: "E2E100") do |c|
      c.discount_type = "fixed_amount"
      c.discount_value = 100
      c.max_redemptions_per_user = 1_000
    end

    puts "E2E data ready: #{store.slug} (#{store.status}), #{product.name}, coupon E2E100"
  end
end
