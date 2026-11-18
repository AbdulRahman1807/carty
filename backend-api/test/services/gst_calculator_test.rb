require "test_helper"

class GstCalculatorTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
    @org.update!(business_settings: { "tax_rate" => 0.18, "gst_state" => "Karnataka" })
    @blr = { "state" => "Karnataka", "country" => "IN" }
    @mum = { "state" => "Maharashtra", "country" => "IN" }
  end

  def calc(lines:, **opts)
    GstCalculator.calculate(lines: lines, organization: @org, address: @blr, **opts)
  end

  test "inclusive pricing extracts GST from the price instead of adding it" do
    r = calc(lines: [{ key: 1, gross: 118 }])
    assert r.inclusive
    assert_equal BigDecimal("18.00"), r.tax_amount
    assert_equal 100.0, r.details[:lines].first[:taxable_value]
  end

  test "exclusive pricing adds GST on top when the store opts out" do
    @org.update!(business_settings: @org.business_settings.merge("prices_include_tax" => false))
    r = calc(lines: [{ key: 1, gross: 100 }])
    assert_not r.inclusive
    assert_equal BigDecimal("18.00"), r.tax_amount
  end

  test "each line uses its own GST rate with the store rate as fallback" do
    r = calc(lines: [{ key: 1, gross: 105, rate: 0.05 }, { key: 2, gross: 118, rate: nil }])
    assert_equal BigDecimal("23.00"), r.tax_amount # 5.00 + 18.00
    assert_equal [0.05, 0.18], r.details[:lines].map { |l| l[:rate] }
  end

  test "intra-state supply splits into CGST and SGST" do
    r = calc(lines: [{ key: 1, gross: 118 }])
    assert_equal "intra_state", r.details[:supply_type]
    assert_equal({ cgst: 9.0, sgst: 9.0, igst: 0.0 }, r.details[:components])
  end

  test "inter-state supply is IGST" do
    r = GstCalculator.calculate(lines: [{ key: 1, gross: 118 }], organization: @org, address: @mum)
    assert_equal "inter_state", r.details[:supply_type]
    assert_equal 18.0, r.details[:components][:igst]
  end

  test "seller state is derived from GSTIN when not configured" do
    @org.update!(business_settings: { "tax_rate" => 0.18 })
    @org.update_columns(storefront_config: (@org.storefront_config || {}).deep_merge("legal" => { "gstin" => "27AAPFU0955K1ZV" }))
    assert_equal "Maharashtra", GstCalculator.seller_state(@org.reload)
    r = GstCalculator.calculate(lines: [{ key: 1, gross: 118 }], organization: @org, address: @mum)
    assert_equal "intra_state", r.details[:supply_type]
  end

  test "shipping is taxed at the highest line rate" do
    r = calc(lines: [{ key: 1, gross: 105, rate: 0.05 }, { key: 2, gross: 118, rate: 0.18 }], shipping_fee: 59)
    assert_equal 0.18, r.details[:shipping][:rate]
    assert_equal 9.0, r.details[:shipping][:tax]
  end

  test "discount reduces taxable value only on eligible lines" do
    r = calc(
      lines: [{ key: 1, gross: 100, rate: 0.05, discount_eligible: false }, { key: 2, gross: 236, rate: 0.18, discount_eligible: true }],
      discount: 118
    )
    lines = r.details[:lines]
    assert_equal 0.0, lines[0][:discount]
    assert_equal 118.0, lines[1][:discount]
    assert_equal 18.0, lines[1][:tax] # (236 - 118) inclusive of 18%
  end

  test "discount allocation always sums exactly to the discount" do
    r = calc(lines: [{ key: 1, gross: 33.33 }, { key: 2, gross: 33.33 }, { key: 3, gross: 33.34 }], discount: 10)
    assert_in_delta 10.0, r.details[:lines].sum { |l| l[:discount] }, 0.0001
  end

  test "GST-exempt (unregistered) stores charge no GST" do
    @org.update_columns(storefront_config: (@org.storefront_config || {}).deep_merge("legal" => { "gst_exempt" => true }))
    r = GstCalculator.calculate(lines: [{ key: 1, gross: 118 }], organization: @org.reload, address: @blr, shipping_fee: 50)
    assert_equal BigDecimal("0"), r.tax_amount
  end

  test "state codes and names normalize to the same state" do
    assert_equal "Karnataka", GstCalculator.normalize_state("KA")
    assert_equal "Karnataka", GstCalculator.normalize_state("29")
    assert_equal "Karnataka", GstCalculator.normalize_state("karnataka")
  end

  test "unrecognised buyer state is never guessed as inter-state" do
    r = GstCalculator.calculate(lines: [{ key: 1, gross: 118 }], organization: @org, address: { "state" => "Atlantis", "country" => "IN" })
    assert_equal "unknown", r.details[:supply_type]
    assert_includes r.details[:warnings], "place_of_supply_unknown"
    assert_equal 0.0, r.details[:components][:igst]
    assert_equal 18.0, r.details[:components][:unsplit]
  end

  test "missing seller state is flagged, not guessed" do
    @org.update!(business_settings: { "tax_rate" => 0.18 })
    r = calc(lines: [{ key: 1, gross: 118 }])
    assert_equal "unknown", r.details[:supply_type]
    assert_includes r.details[:warnings], "seller_state_unknown"
  end

  test "deliveries outside India are exports and flagged for LUT/zero-rating review" do
    r = GstCalculator.calculate(lines: [{ key: 1, gross: 118 }], organization: @org, address: { "country" => "US", "state" => "CA" })
    assert_equal "export", r.details[:supply_type]
    assert_includes r.details[:warnings], "export_check_lut_zero_rating"
  end

  test "proportional shipping method apportions shipping by line value at each line's rate" do
    @org.update!(business_settings: @org.business_settings.merge("shipping_tax_method" => "proportional"))
    r = calc(lines: [{ key: 1, gross: 105, rate: 0.05 }, { key: 2, gross: 315, rate: 0.18 }], shipping_fee: 100)
    parts = r.details[:shipping][:parts]
    assert_equal "proportional", r.details[:shipping][:method]
    assert_equal [25.0, 75.0], parts.map { |p| p[:amount] }
    assert_equal [0.05, 0.18], parts.map { |p| p[:rate] }
    assert_in_delta 1.19 + 11.44, r.details[:shipping][:tax], 0.001
  end

  test "highest-rate shipping method remains the default" do
    r = calc(lines: [{ key: 1, gross: 105, rate: 0.05 }], shipping_fee: 105)
    assert_equal "highest_rate", r.details[:shipping][:method]
    assert_equal 5.0, r.details[:shipping][:tax]
  end

  test "product GST rate must be an official rate" do
    product = products(:tshirt)
    product.gst_rate = 0.12 # 12% slab was removed in Sept 2025
    assert_not product.valid?
    assert_match "official GST rate", product.errors[:gst_rate].join
    %w[0 0.0025 0.015 0.03 0.05 0.18 0.40].each do |rate|
      product.gst_rate = rate
      product.valid?
      assert_empty product.errors[:gst_rate], "#{rate} should be allowed"
    end
  end

  test "store settings reject unofficial default rates and a GST state that contradicts the GSTIN" do
    assert_not @org.update(business_settings: { "tax_rate" => 0.28 })
    @org.reload.update_columns(storefront_config: (@org.storefront_config || {}).deep_merge("legal" => { "gstin" => "29AAPFU0955K1ZV" }))
    assert_not @org.reload.update(business_settings: { "tax_rate" => 0.18, "gst_state" => "Maharashtra" })
    assert @org.update(business_settings: { "tax_rate" => 0.18, "gst_state" => "Karnataka" })
  end

  test "a placed order keeps its original GST breakdown when product and store tax settings change" do
    product = products(:tshirt)
    variant = product_variants(:tshirt_medium)
    product.update_columns(gst_rate: 0.05, hsn_code: "6109")
    order = Order.create!(user: users(:customer), organization: @org, shipping_address: @blr.merge("zip_code" => "560001", "city" => "Bengaluru").to_json)
    order.order_items.create!(product_id: product.id, product_variant_id: variant.id, product_name: product.name,
                              price: variant.price, quantity: 2, gst_rate: 0.05, hsn_code: "6109")
    # Adding the line prices the order and snapshots its terms (pricing_details), locking them.
    order.reload
    assert order.financial_locked?
    assert_equal "0.05", order.pricing_details.dig("tax_details", "lines", 0, "rate")
    snapshot = order.attributes.slice("subtotal", "tax", "shipping_fee", "total", "pricing_details")

    # Merchant later reclassifies the product and changes store tax settings
    product.update_columns(gst_rate: 0.18, hsn_code: "6205")
    @org.update!(business_settings: { "tax_rate" => 0.40, "prices_include_tax" => false, "shipping_tax_method" => "proportional" })

    order.reload
    assert_equal false, order.recalculate_totals, "locked orders must refuse recalculation"
    order.order_items.first.touch
    assert_equal snapshot, order.reload.attributes.slice("subtotal", "tax", "shipping_fee", "total", "pricing_details")
    assert_equal BigDecimal("0.05"), order.order_items.first.gst_rate
    assert_equal "6109", order.order_items.first.hsn_code
    assert_not order.update(tax: 1.0), "financial fields of a priced order are immutable"
  end

  test "checkout total equals listed prices plus shipping under inclusive pricing" do
    product = products(:tshirt)
    variant = product_variants(:tshirt_medium)
    product.update_columns(gst_rate: 0.05)
    result = PricingService.calculate(items: [{ product_variant_id: variant.id, quantity: 2 }], shipping_address: @blr.merge("zip_code" => "560001", "city" => "Bengaluru"), organization: @org)

    assert_equal ((variant.price * 2) + 50).round(2).to_f, result[:total]
    assert result[:pricing_details]["tax_inclusive"]
    assert_equal "0.05", result[:pricing_details]["tax_details"]["lines"].first["rate"]
  end
end

class InvoiceSequenceTest < ActiveSupport::TestCase
  setup do
    @org = organizations(:default)
  end

  test "numbers are sequential per financial year and at most 16 characters" do
    at = Time.zone.parse("2026-11-09 12:00 IST")
    first = InvoiceSequence.next_number!(@org, at: at)
    second = InvoiceSequence.next_number!(@org, at: at)

    assert_equal "INV/26-27/000001", first
    assert_equal "INV/26-27/000002", second
    assert_operator first.length, :<=, 16
  end

  test "financial year runs April to March in IST" do
    assert_equal "2025-26", InvoiceSequence.fiscal_year_for(Time.zone.parse("2026-03-31 23:00 IST"))
    assert_equal "2026-27", InvoiceSequence.fiscal_year_for(Time.zone.parse("2026-04-01 00:30 IST"))
  end

  test "a new financial year restarts numbering" do
    InvoiceSequence.next_number!(@org, at: Time.zone.parse("2027-03-15 IST"))
    assert_equal "INV/27-28/000001", InvoiceSequence.next_number!(@org, at: Time.zone.parse("2027-04-02 IST"))
  end

  test "an order receives one invoice number when it is first marked paid" do
    order = Order.create!(user: users(:customer), organization: @org, shipping_address: "{}")
    assert_nil order.invoice_number

    order.update!(status: "confirmed", payment_status: "paid")
    number = order.reload.invoice_number
    assert_match %r{\AINV/\d{2}-\d{2}/\d{6}\z}, number
    assert order.invoiced_at.present?

    order.update!(status: "processing")
    assert_equal number, order.reload.invoice_number
  end

  test "invoice prefix is configurable" do
    @org.update!(business_settings: { "invoice_prefix" => "SHOP" })
    assert_match %r{\ASHOP/\d{2}-\d{2}/}, InvoiceSequence.next_number!(@org)
  end

  test "invalid invoice prefixes are rejected by store settings validation" do
    assert_not @org.update(business_settings: { "invoice_prefix" => "ab-c!" })
    assert_not @org.update(business_settings: { "invoice_prefix" => "TOOLONG" })
  end

  test "invoice numbers stay unique per store across concurrent-style sequential calls" do
    numbers = Array.new(5) { InvoiceSequence.next_number!(@org) }
    assert_equal numbers.uniq.size, 5
  end

  test "a prefix is locked once its series has a document this financial year, and free otherwise" do
    @org.update!(business_settings: (@org.business_settings || {}).merge("invoice_prefix" => "INV", "credit_note_prefix" => "CN"))
    assert @org.update(business_settings: @org.business_settings.merge("invoice_prefix" => "ACM")), "no invoice yet: may change"

    InvoiceSequence.next_number!(@org.reload, at: Time.current)
    assert_not @org.update(business_settings: @org.business_settings.merge("invoice_prefix" => "XYZ"))
    assert_match(/invoice_prefix can't change during financial year/, @org.errors.full_messages.join)

    @org.reload
    assert @org.update(business_settings: @org.business_settings.merge("credit_note_prefix" => "CRN")), "no credit note yet: may change"
    assert @org.update(business_settings: @org.business_settings.merge("shipping_flat_rate" => 75)), "other settings stay editable"
  end

  test "last year's documents don't lock the prefix for a new financial year" do
    InvoiceSequence.create!(org_id: @org.id, document_type: "invoice", fiscal_year: "2019-20", last_number: 42)
    assert @org.update(business_settings: (@org.business_settings || {}).merge("invoice_prefix" => "NEW"))
  end
end

class InvoiceSequenceConcurrencyTest < ActiveSupport::TestCase
  # Real commits on separate connections, so row locks and unique indexes are exercised.
  self.use_transactional_tests = false

  setup do
    @org = Organization.create!(name: "Invoice Concurrency #{SecureRandom.hex(3)}", slug: "inv-conc-#{SecureRandom.hex(4)}", is_active: true, status: "published")
  end

  teardown do
    InvoiceSequence.where(org_id: @org.id).delete_all
    @org.delete
  end

  test "parallel payment confirmations get unique, gapless invoice numbers" do
    threads_count = 3 # must stay below the test connection pool size (5) minus the main thread
    barrier = Concurrent::CyclicBarrier.new(threads_count)
    numbers = Concurrent::Array.new
    errors = Concurrent::Array.new

    threads = Array.new(threads_count) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          barrier.wait
          ActiveRecord::Base.transaction { numbers << InvoiceSequence.next_number!(@org) }
        rescue StandardError => e
          errors << e
        end
      end
    end
    threads.each(&:join)

    assert_empty errors.map(&:message)
    assert_equal threads_count, numbers.uniq.size
    assert_equal (1..threads_count).to_a, numbers.map { |n| n.split("/").last.to_i }.sort
  end

  test "a rolled-back confirmation does not burn an invoice number" do
    InvoiceSequence.transaction do
      InvoiceSequence.next_number!(@org)
      raise ActiveRecord::Rollback
    end
    assert_match %r{/000001\z}, InvoiceSequence.transaction { InvoiceSequence.next_number!(@org) }
  end
end
