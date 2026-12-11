# frozen_string_literal: true

# A stock figure typed into an admin form is only saved if nothing else changed the stock since
# the form opened (an order, a cancellation, a restock). The form sends the figure it loaded as
# `stock_was`:
#
# - stock equals stock_was: the admin left it alone, so it isn't written (the current stock,
#   which may have changed through sales, stays).
# - stock differs and the current stock still equals stock_was: saved.
# - stock differs and the current stock doesn't: a Conflict, and nothing is saved.
#
# Without stock_was (an API call that sets stock outright), stock is written as given.
#
# Call inside the transaction that saves: the variants stay locked (in id order, as checkout
# locks them) until it commits.
class StockEdit
  class Conflict < StandardError; end

  # attrs_list: variant attributes, each with "id" for an existing variant: a list, or the form's
  # index-keyed fields ({ "0" => {...} }). Returns them as a list, without "stock_was", and without
  # "stock" where it is unchanged. Raises Conflict naming every variant whose stock moved since the
  # form opened.
  def self.reconcile!(variants_scope, attrs_list)
    attrs_list = attrs_list.values if attrs_list.respond_to?(:values)
    attrs_list = attrs_list.map { |attrs| attrs.to_h.stringify_keys }
    edited = attrs_list.select { |attrs| attrs["id"].present? && attrs.key?("stock_was") }
    current = locked_stock(variants_scope, edited.map { |attrs| attrs["id"].to_i })

    conflicts = edited.filter_map { |attrs| settle(attrs, current[attrs["id"].to_i]) }
    raise Conflict, "Stock changed since you opened this product (#{conflicts.join('; ')}). Reload it, then set the stock again." if conflicts.any?

    attrs_list
  end

  # Drops stock_was, and stock when the admin left it alone; returns a conflict message when the
  # admin changed a stock that something else changed too.
  def self.settle(attrs, variant)
    seen = Integer(attrs.delete("stock_was").to_s, exception: false)
    return if seen.nil? || variant.nil?
    if Integer(attrs["stock"].to_s, exception: false) == seen
      attrs.delete("stock")
      return
    end
    return if variant[:stock] == seen

    "#{variant[:label]} changed from #{seen} to #{variant[:stock]}"
  end
  private_class_method :settle

  def self.locked_stock(variants_scope, ids)
    return {} if ids.empty?

    variants_scope.where(id: ids).order(:id).lock.pluck(:id, :name, :sku, :stock)
                  .to_h { |id, name, sku, stock| [id, { stock: stock, label: "#{name} (#{sku})" }] }
  end
  private_class_method :locked_stock
end
