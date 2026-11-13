# frozen_string_literal: true

# Formatting shared by every transactional email (customer and staff).
module EmailHelper
  # ₹ with Indian digit grouping: 1234567.5 -> "₹12,34,567.50".
  def inr(amount)
    value = BigDecimal((amount || 0).to_s).round(2, BigDecimal::ROUND_HALF_UP)
    sign = value.negative? ? "-" : ""
    rupees, paise = format("%.2f", value.abs).split(".")
    grouped = if rupees.length > 3
                head = rupees[0...-3].reverse.scan(/\d{1,2}/).join(",").reverse
                "#{head},#{rupees[-3..]}"
    else
                rupees
    end
    "#{sign}₹#{grouped}.#{paise}"
  end

  def email_date(time)
    time&.in_time_zone("Asia/Kolkata")&.strftime("%-d %B %Y")
  end

  # "Product (Variant)", leaving out a product's default variant ("<Product> - Default" or a
  # variant named like the product), which only repeats the product name.
  def item_label(order_item)
    product = order_item.product_name.to_s
    variant = order_item.product_variant&.name.to_s.strip
    return product if variant.blank? || variant.casecmp?(product) || variant.match?(/\A(#{Regexp.escape(product)}\s*-\s*)?default\z/i)

    "#{product} (#{variant})"
  end

  # Delivery address as display lines, from the order's address snapshot.
  def address_lines(order)
    address = order.shipping_address.is_a?(String) ? (JSON.parse(order.shipping_address) rescue {}) : order.shipping_address.to_h
    address = address.to_h.stringify_keys
    city_line = [address["city"], address["state"], address["zip_code"].presence || address["postal_code"]].compact_blank.join(", ")
    [address["full_name"].presence || address["name"], address["address"].presence || address["address_line1"], city_line,
     address["phone"].presence && "Phone: #{address['phone']}",].compact_blank
  end

  # Link to the order in the customer's account. Guest orders have no account page (their
  # receipt link only works in the browser that placed the order), so they get none.
  def customer_order_url(order)
    return nil if order.guest? || order.user.nil?

    "#{Rails.configuration.client_url}/order-confirmation/#{ERB::Util.url_encode(order.order_number)}"
  end

  def admin_orders_url
    "#{Rails.configuration.client_url}/admin/orders"
  end

  # One line for the totals block: inclusive stores show GST as included, never as an extra charge.
  def gst_summary_line(order)
    details = order.pricing_details.is_a?(String) ? (JSON.parse(order.pricing_details) rescue {}) : order.pricing_details.to_h
    inclusive = details.dig("tax_details", "inclusive") == true || details["tax_inclusive"] == true
    return nil unless order.tax.to_d.positive?

    inclusive ? "Includes #{inr(order.tax)} GST" : "GST: #{inr(order.tax)}"
  end
end
