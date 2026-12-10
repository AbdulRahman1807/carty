# frozen_string_literal: true

# What returned units of an order are worth: their share of what the customer actually paid,
# read from the pricing snapshot taken when the order was placed (pricing_details "tax_details"
# "lines"). A line's value is its taxable value plus its GST, so the coupon's share of the line is
# already taken off and, in a tax-exclusive store, the GST charged on top is included.
#
# Units are valued cumulatively per line: units a+1..b of a line that paid P for q units are worth
# round(P * b / q) - round(P * a / q). Returns of the same line never drift, and once every unit
# has come back they add up to exactly what the line paid. Shipping goes back with the last
# returned units, so a whole order returned in any number of returns refunds its total.
#
# Orders priced before the snapshot had lines are valued from their totals: each line gets its
# share of (total - shipping) in proportion to its value, and the result has no tax breakdown.
class ReturnValuation
  ZERO = BigDecimal("0")

  # amount: what the units are worth. lines: per snapshot line, { "key", "hsn_code", "rate",
  # "taxable_value", "tax", "amount" } (nil for an order without a snapshot). shipping: the same
  # for shipping when includes_shipping, else nil.
  Result = Struct.new(:amount, :lines, :shipping, :includes_shipping, keyword_init: true) do
    def itemized?
      !lines.nil?
    end
  end

  def initialize(order)
    @order = order
    @items = order.order_items.to_a
  end

  # items: [[order_item, units returning]]. returned_before: { order_item_id => units already in
  # returns that count (OrderReturnService::ACTIVE_RETURN_STATUSES) }, not counting these.
  def value(items, returned_before)
    returning = items.each_with_object(Hash.new(0)) { |(item, units), acc| acc[item.id] += units.to_i }
    lines = returned_lines(returning, returned_before)
    all_back = @items.sum { |i| returned_before[i.id].to_i + returning[i.id] } >= @items.sum(&:quantity)
    shipping = shipping_value if all_back
    amount = lines.sum(ZERO) { |l| l["amount"] } + (shipping ? shipping["amount"] : ZERO)

    Result.new(amount: amount, lines: (itemized? ? lines : nil), shipping: shipping, includes_shipping: all_back)
  end

  private

  # The value of each line with units in this return, after the units of it returned before.
  def returned_lines(returning, returned_before)
    groups.filter_map do |key, group|
      units_now = group[:items].sum { |i| returning[i.id] }
      next if units_now.zero?

      before = group[:items].sum { |i| returned_before[i.id].to_i }
      line_value(key, group, before, before + units_now)
    end
  end

  # Order items by snapshot line key (variant, or product when there is none), with what each key paid.
  def groups
    @groups ||= @items.group_by { |i| line_key(i) }.to_h do |key, group_items|
      snapshot = snapshot_lines.select { |l| l["key"].to_s == key }
      [key, { items: group_items, quantity: group_items.sum(&:quantity), snapshot: snapshot.first,
              taxable: snapshot.sum(ZERO) { |l| decimal(l["taxable_value"]) },
              tax: snapshot.sum(ZERO) { |l| decimal(l["tax"]) },
              paid: itemized? ? snapshot.sum(ZERO) { |l| decimal(l["taxable_value"]) + decimal(l["tax"]) } : legacy_paid(group_items), },]
    end
  end

  def line_value(key, group, from, to)
    share = ->(value) { cumulative(value, from, to, group[:quantity]) }
    line = group[:snapshot] || {}
    taxable = share.call(group[:taxable])
    tax = share.call(group[:tax])
    {
      "key" => line["key"] || key, "hsn_code" => line["hsn_code"], "rate" => line["rate"],
      "taxable_value" => taxable, "tax" => tax, "amount" => share.call(group[:paid]),
    }
  end

  def cumulative(value, from, to, quantity)
    return ZERO unless quantity.positive?

    round(value * [to, quantity].min / quantity) - round(value * [from, quantity].min / quantity)
  end

  # What is left of the order total once every line is accounted for: the shipping charge and
  # its GST.
  def shipping_value
    lines_paid = groups.values.sum(ZERO) { |g| g[:paid] }
    amount = [decimal(@order.total) - lines_paid, ZERO].max
    snapshot = tax_details["shipping"].is_a?(Hash) ? tax_details["shipping"] : {}
    tax = itemized? ? decimal(snapshot["tax"]) : ZERO
    { "amount" => amount, "taxable_value" => amount - tax, "tax" => tax }
  end

  # An order without line snapshots: its share of (total - shipping) by line value.
  def legacy_paid(group_items)
    gross = @items.sum(ZERO) { |i| line_gross(i) }
    return ZERO unless gross.positive?

    goods = [decimal(@order.total) - decimal(@order.shipping_fee), ZERO].max
    round(goods * group_items.sum(ZERO) { |i| line_gross(i) } / gross)
  end

  def line_gross(item)
    item.total.present? && item.total.positive? ? decimal(item.total) : decimal(item.price) * item.quantity
  end

  def line_key(item)
    (item.product_variant_id || item.product_id).to_s
  end

  def itemized?
    snapshot_lines.any? && @items.all? { |i| snapshot_lines.any? { |l| l["key"].to_s == line_key(i) } }
  end

  def snapshot_lines
    @snapshot_lines ||= Array(tax_details["lines"]).map { |l| l.to_h.stringify_keys }
  end

  def tax_details
    @tax_details ||= begin
      pd = @order.pricing_details
      pd = (JSON.parse(pd) rescue {}) if pd.is_a?(String)
      details = pd.is_a?(Hash) ? (pd["tax_details"] || pd[:tax_details]) : nil
      details.is_a?(Hash) ? details.deep_stringify_keys : {}
    end
  end

  def decimal(value)
    BigDecimal((value.presence || 0).to_s)
  end

  def round(value)
    value.round(2, BigDecimal::ROUND_HALF_UP)
  end
end
