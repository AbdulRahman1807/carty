# frozen_string_literal: true

# Who may review a product: a signed-in customer of the store who has received it. Orders count
# once delivered (delivered_at is set when the courier delivers, or cash is collected), so a
# review comes from someone who has the product in their hands, and stays possible if they later
# return it. Guest checkouts have no account to review from, and the store's own team can't
# review its products (reviews from the seller's staff aren't genuine customer reviews).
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
  }.freeze

  # nil reason when allowed.
  def self.check(user:, product:)
    Result.new(reason_for(user, product))
  end

  # The customer has received this product in an order of this store.
  def self.verified_purchase?(user:, product:)
    return false unless user.present? && product.present?
    return false if user.respond_to?(:guest?) && user.guest?

    Order.joins(:order_items)
         .where.not(delivered_at: nil)
         .exists?(user_id: user.id, org_id: product.org_id, order_items: { product_id: product.id })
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
end
