# app/models/order_item.rb
class OrderItem < ApplicationRecord
  belongs_to :order
  belongs_to :product
  belongs_to :product_variant, optional: true

  validates :price, numericality: { greater_than: 0 }
  validates :quantity, numericality: { greater_than: 0 }
  validate :product_matches_order_organization
  validate :variant_matches_product
  validate :prevent_item_addition_when_locked, on: :create
  validate :prevent_item_mutation_when_locked, on: :update

  before_validation :copy_product_name
  before_save :calculate_total
  before_destroy :prevent_item_destruction_when_locked
  after_save :update_order_totals
  after_destroy :update_order_totals

  def variant_name
    if order&.pricing_details.present?
      pd = order.pricing_details.is_a?(Hash) ? order.pricing_details : (JSON.parse(order.pricing_details) rescue nil)
      items_list = pd&.dig("items") || pd&.dig(:items)
      if items_list.is_a?(Array)
        item_snap = items_list.find { |i| (i["product_variant_id"] || i[:product_variant_id]) == product_variant_id }
        snap_name = item_snap&.dig("variant_name") || item_snap&.dig(:variant_name)
        return snap_name if snap_name.present?
      end
    end

    product_variant&.name
  end

  def product_description
    if order&.pricing_details.present?
      pd = order.pricing_details.is_a?(Hash) ? order.pricing_details : (JSON.parse(order.pricing_details) rescue nil)
      items_list = pd&.dig("items") || pd&.dig(:items)
      if items_list.is_a?(Array)
        item_snap = items_list.find { |i| (i["product_variant_id"] || i[:product_variant_id]) == product_variant_id }
        snap_desc = item_snap&.dig("product_description") || item_snap&.dig(:product_description)
        return snap_desc if snap_desc.present?
      end
    end

    product&.description
  end

  private

  def prevent_item_addition_when_locked
    return if order.nil? || order.new_record? || (order.respond_to?(:initial_order_creation?) && order.initial_order_creation?)
    return unless order.persisted? && order.financial_locked?

    errors.add(:base, "Cannot add line items to an order with established financial terms")
  end

  def prevent_item_mutation_when_locked
    return unless order&.persisted? && order&.financial_locked?

    protected_attrs = %w[price quantity total product_id product_variant_id product_name]
    decimal_attrs = %w[price total]
    integer_attrs = %w[quantity product_id product_variant_id]

    mutated = protected_attrs.select do |attr|
      if attribute_changed?(attr)
        old_val = attribute_was(attr)
        new_val = public_send(attr)
        if old_val.nil? && new_val.nil?
          false
        elsif decimal_attrs.include?(attr)
          old_val.to_d != new_val.to_d
        elsif integer_attrs.include?(attr)
          old_val.to_i != new_val.to_i
        else
          old_val.to_s != new_val.to_s
        end
      else
        false
      end
    end

    if mutated.any?
      errors.add(:base, "Line items are immutable for locked order (attempted to modify: #{mutated.join(', ')})")
    end
  end

  def prevent_item_destruction_when_locked
    return if order.nil? || Order.destroying_order?(order_id)

    if order.financial_locked?
      errors.add(:base, "Cannot remove items from an order with established financial terms")
      throw(:abort)
    end
  end

  def product_matches_order_organization
    return unless order && product
    if order.org_id != product.org_id
      errors.add(:product, "must belong to the order's store")
    end
  end

  def variant_matches_product
    return unless product && product_variant
    if product_variant.product_id != product.id
      errors.add(:product_variant, "must belong to the selected product")
    end
  end

  def calculate_total
    self.total = (price.to_d * quantity.to_i).round(2, BigDecimal::ROUND_HALF_UP)
  end

  def copy_product_name
    self.product_name ||= product.name if product
  end

  def update_order_totals
    return if order.nil? || order.destroyed?
    return if order.persisted? && order.financial_locked?

    order.recalculate_totals
  end
end
