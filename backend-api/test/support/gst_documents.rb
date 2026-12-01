# frozen_string_literal: true

# A GST-registered store (Maharashtra) and cash-on-delivery orders placed through the API, for
# tests of the GST documents (TaxInvoicePdf, CreditNotePdf).
module GstDocuments
  def setup_gst_store
    @store = organizations(:default)
    @customer = users(:customer)
    @staff = users(:staff)
    @product = products(:tshirt)
    @variant = product_variants(:tshirt_medium)
    @product.update!(hsn_code: "6109", gst_rate: BigDecimal("0.05"))
    legal = { "legal_entity_name" => "Carty Retail LLP", "registered_address" => "4 Residency Road, Pune, Maharashtra 411001",
              "gstin" => "27ABCDE1234F1Z5", "customer_support_email" => "help@carty.example", }
    @store.update!(storefront_config: @store.storefront_config.to_h.deep_merge("legal" => legal),
                   business_settings: @store.business_settings.merge("cod_enabled" => true))
  end

  def gst_address(state: "Maharashtra")
    { full_name: "Riya Sen", email: "riya@example.com", phone: "9876543210", address: "12 MG Road", city: "Pune", state: state, zip_code: "411001" }
  end

  # A cash-on-delivery order, shipped: its tax invoice is issued when it ships. A guest order's
  # token is left in @guest_token.
  def shipped_cod_order(state: "Maharashtra", coupon: nil, user: @customer)
    headers = user ? auth_headers_for(user) : {}
    post api_v1_orders_url, params: { order: { shipping_address: gst_address(state: state), payment_method: "cash_on_delivery", coupon_code: coupon },
                                      items: [{ product_id: @product.id, product_variant_id: @variant.id, quantity: 2 }], },
                            headers: headers, as: :json
    assert_response :created
    order = Order.find(response.parsed_body.dig("data", "id"))
    @guest_token = response.parsed_body.dig("data", "guest_token")
    OrderFulfillmentService.ship!(order, carrier_name: "Delhivery", tracking_number: "1234567890123", actor: @staff)
    order.reload
  end

  def pdf_text(pdf)
    PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n").gsub(/\s+/, " ")
  end
end
