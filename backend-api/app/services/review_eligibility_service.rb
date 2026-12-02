# frozen_string_literal: true

# Who may review a product: someone who has received it. Orders count once delivered (delivered_at
# is set when the courier delivers, or cash is collected), so a review comes from someone who has the
# product in their hands, and stays possible if they later return it.
#
# Two ways in, with the same rules:
# - check: a signed-in customer reviewing from the product page.
# - check_order: the emailed review link, which names an order. A guest checkout has no account, so
#   its review belongs to the order; the same email can't review a product twice by ordering it twice.
#
# The store's own team can't review its products (reviews from the seller's staff aren't genuine
# customer reviews), whichever way they come in.
class ReviewEligibilityService
  Result = Struct.new(:reason) do
    def allowed? = reason.nil?
  end

  MESSAGES = {
    not_signed_in: "Sign in to review this product.",
    guest: "Sign in with your account to review this product.",
    store_team: "Store team accounts can't review the store's own products.",
    wrong_store: "This product isn't sold by your store account.",
    not_purchased: "Only customers who have received this product can review it.",
    already_reviewed: "You have already reviewed this product.",
    not_delivered: "This order hasn't been delivered yet. You can review it once it has.",
    not_in_order: "This product isn't in that order.",
    product_unavailable: "This product is no longer on sale, so it can't be reviewed.",
    account_closed: "The account for this order has been closed.",
  }.freeze

  # nil reason when allowed.
  def self.check(user:, product:)
    Result.new(reason_for(user, product))
  end

  # The order's own customer (or its guest) reviewing one of its products.
  def self.check_order(order:, product:)
    Result.new(order_reason_for(order, product))
  end

  # The delivered order, of this store, that lets this customer review the product; nil if none.
  def self.delivered_order_for(user:, product:)
    return nil unless user.present? && product.present?
    return nil if user.respond_to?(:guest?) && user.guest?

    Order.joins(:order_items)
         .where.not(delivered_at: nil)
         .where(user_id: user.id, org_id: product.org_id, order_items: { product_id: product.id })
         .order(:delivered_at).last
  end

  # The customer has received this product in an order of this store.
  def self.verified_purchase?(user:, product:)
    delivered_order_for(user: user, product: product).present?
  end

  def self.reason_for(user, product)
    return :not_signed_in if user.blank?
    return :guest if user.guest?
    return :store_team if user.store_team?
    return :wrong_store unless user.org_id == product.org_id
    return :already_reviewed if product.reviews.exists?(user_id: user.id)
    return :not_purchased unless verified_purchase?(user: user, product: product)

    nil
  end
  private_class_method :reason_for

  def self.order_reason_for(order, product)
    owner = order.user
    return :account_closed if owner.blank? || owner.deleted?
    return :store_team if owner.store_team?
    return :not_delivered if order.delivered_at.blank?
    return :wrong_store unless order.org_id == product.org_id
    return :not_in_order unless order.order_items.exists?(product_id: product.id)
    return :product_unavailable unless product.status == "active"

    already_reviewed?(order, owner, product) ? :already_reviewed : nil
  end
  private_class_method :order_reason_for

  # An account has one review per product. A guest's is tied to the order, and the same email
  # (ignoring case) can't review it again through another order.
  def self.already_reviewed?(order, owner, product)
    return product.reviews.exists?(user_id: owner.id) unless owner.guest?
    return true if product.reviews.exists?(order_id: order.id)

    email = order.customer_email.to_s.strip.downcase
    email.present? && product.reviews.where(user_id: nil).includes(:order).any? { |review| review.author_email.to_s.strip.downcase == email }
  end
  private_class_method :already_reviewed?
end
