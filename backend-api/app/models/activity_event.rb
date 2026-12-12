# frozen_string_literal: true

# The store's activity log: an append-only record of sensitive actions in the admin panel,
# shown to owners in Settings › Activity. Each entry keeps who did it (copied at the time, so it
# still reads correctly after the account changes), what changed from what to what, and where
# the request came from. Entries are never edited or deleted by the app.
#
#   ActivityEvent.record!(action: "store.published", actor: current_user, subject: store)
class ActivityEvent < ApplicationRecord
  ACTIONS = {
    "settings.updated" => "Changed settings",
    "store.published" => "Published the store",
    "store.unpublished" => "Unpublished the store",
    "team.invited" => "Invited a team member",
    "team.invitation_resent" => "Resent a team invitation",
    "team.invitation_accepted" => "Accepted a team invitation",
    "team.role_changed" => "Changed a team member's role",
    "team.removed" => "Removed a team member",
    "payment.refunded" => "Refunded a payment",
    "payment.refund_recorded" => "Recorded a refund paid outside Razorpay",
    "refund.marked_failed" => "Marked a refund Razorpay never received as failed",
    "payment_review.resolved" => "Resolved a payment review",
    "order.cancelled" => "Cancelled an order",
    "order.created_for_customer" => "Created an order for a customer",
    "order.returned_to_origin" => "Marked an order returned by the courier",
    "return.completed" => "Received a return",
    "coupon.created" => "Created a coupon",
    "coupon.updated" => "Changed a coupon",
    "coupon.deleted" => "Deleted a coupon",
    "collection.created" => "Created a collection",
    "collection.updated" => "Changed a collection",
    "collection.deleted" => "Deleted a collection",
    "review.approved" => "Approved a review",
    "review.rejected" => "Rejected a review",
    "review.reopened" => "Sent a review back to the queue",
    "review.replied" => "Replied to a review",
    "review.reply_removed" => "Removed a reply to a review",
    "banner.created" => "Added a homepage banner",
    "banner.updated" => "Changed a homepage banner",
    "banner.deleted" => "Removed a homepage banner",
    "announcement.created" => "Added an announcement",
    "announcement.updated" => "Changed an announcement",
    "announcement.deleted" => "Removed an announcement",
    "homepage.updated" => "Rearranged the homepage",
    "store_content.updated" => "Changed the About or FAQ page",
    "categories.reordered" => "Reordered categories",
    "category.fields_reordered" => "Reordered a category's product fields",
    "product_field.created" => "Added a product field",
    "product_field.updated" => "Changed a product field",
    "product_field.deleted" => "Removed a product field",
    "product_fields.reordered" => "Reordered product fields",
    "product_field.specifications_linked" => "Turned specifications into field values",
    "products.imported" => "Imported products from a spreadsheet",
    "customer.deleted" => "Deleted a customer account",
  }.freeze

  belongs_to :organization, foreign_key: :org_id, inverse_of: false
  belongs_to :actor, class_name: "User", optional: true, inverse_of: false
  belongs_to :subject, polymorphic: true, optional: true

  validates :action, inclusion: { in: ACTIONS.keys }

  scope :recent_first, -> { order(created_at: :desc, id: :desc) }

  def self.record!(action:, actor:, subject: nil, store: nil, changes: {}, metadata: {})
    store ||= actor&.organization || Current.store || Organization.current_store
    create!(
      org_id: store.id,
      actor: actor,
      actor_name: actor&.name,
      actor_email: actor&.email_address,
      actor_role: actor&.role,
      action: action,
      subject: subject,
      subject_label: label_for(subject),
      changes_made: changes,
      metadata: metadata,
      ip_address: Current.request_ip,
      request_id: Current.request_id
    )
  end

  # Field-by-field differences between two (nested) hashes, keyed by dotted path:
  #   diff({ "a" => { "b" => 1 } }, { "a" => { "b" => 2 } }) # => { "a.b" => { "from" => 1, "to" => 2 } }
  # Lists are compared whole. Blank strings and nil count as the same (an emptied field).
  def self.diff(before, after, prefix = nil)
    before = before.is_a?(Hash) ? before.stringify_keys : {}
    after = after.is_a?(Hash) ? after.stringify_keys : {}

    (before.keys | after.keys).sort.each_with_object({}) do |key, changes|
      path = [prefix, key].compact.join(".")
      old_value = before[key]
      new_value = after[key]

      if old_value.is_a?(Hash) || new_value.is_a?(Hash)
        changes.merge!(diff(old_value, new_value, path))
      elsif normalized(old_value) != normalized(new_value)
        changes[path] = { "from" => old_value, "to" => new_value }
      end
    end
  end

  def self.money(amount)
    Inr.decimal(amount)
  end

  def self.label_for(subject)
    case subject
    when nil then nil
    when User then [subject.name.presence, subject.email_address].compact.join(" · ")
    when Order then "Order #{subject.order_number}"
    when Payment then "Payment #{subject.gateway_payment_id || subject.id} on order #{subject.order&.order_number}"
    when OrderReturn then "Return ##{subject.id} on order #{subject.order&.order_number}"
    when Organization, ProductField then subject.name
    when Collection then "Collection “#{subject.name}”"
    when Coupon then "Coupon #{subject.code}"
    when Review then "Review on “#{subject.product&.name}”"
    when Banner then "Banner “#{subject.title}”"
    when Announcement then "Announcement “#{subject.message.to_s.truncate(60)}”"
    else "#{subject.class.name} ##{subject.id}"
    end
  end

  def self.normalized(value)
    value.respond_to?(:empty?) && value.empty? ? nil : value
  end
  private_class_method :normalized

  def description
    ACTIONS.fetch(action, action)
  end

  # The log is append-only.
  def readonly?
    persisted? || super
  end
end
