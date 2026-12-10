class User < ApplicationRecord
  INVITATION_TTL = 7.days
  # The internal account guest checkout orders belong to (User.guest_checkout_for!). The address
  # is reserved: no one can sign up with it, sign in to it or delete it.
  GUEST_CHECKOUT_EMAIL_PREFIX = "guest-orders+"

  has_secure_password
  generates_token_for :password_reset, expires_in: 15.minutes do
    password_salt&.last(10)
  end
  # The link in a team invitation. It stops working once the password is set, when the
  # invitation is sent again (new invited_at) or when the member is removed (role changes).
  generates_token_for :team_invitation, expires_in: INVITATION_TTL do
    [password_salt&.last(10), role, invited_at&.to_i]
  end
  has_many :addresses, dependent: :destroy
  has_many :user_sessions, dependent: :delete_all
  has_many :orders, dependent: :restrict_with_error
  has_many :coupon_redemptions, dependent: :destroy
  has_many :reviews, dependent: :destroy
  has_many :wishlist_items, dependent: :delete_all
  has_many :stock_alerts, dependent: :delete_all
  has_one :cart, dependent: :destroy
  has_many :cart_migrations, dependent: :destroy

  scope :active, -> { where(deleted_at: nil) }
  scope :without_guest_checkout, -> { where.not("users.email_address LIKE ?", "#{GUEST_CHECKOUT_EMAIL_PREFIX}%") }

  # The store team runs the admin panel. Owners can do everything; staff handle the catalogue,
  # collections, the online store's content, orders, shipping, cancellations, returns and reviews,
  # but not settings, the team, the activity log or refunds issued by hand. See Ability and
  # StoreTeamAccess.
  enum :role, {
    owner: "owner",
    staff: "staff",
    customer: "customer",
  }
  STORE_TEAM_ROLES = %w[owner staff].freeze

  scope :store_team, -> { where(role: STORE_TEAM_ROLES) }

  validates :role, inclusion: { in: roles.keys }
  validate :store_keeps_an_owner, on: :update
  before_destroy :ensure_not_last_owner, prepend: true
  validates :password, length: { minimum: 8 }, if: -> { new_record? || !password.nil? }
  validates :email_address, format: { with: URI::MailTo::EMAIL_REGEXP }, if: :email_address_changed?
  validate :guest_checkout_address_reserved, if: :email_address_changed?
  validates :email_address, uniqueness: { scope: :org_id, conditions: -> { where(deleted_at: nil) }, message: "is already in use" }
  validates :phone_number, uniqueness: { scope: :org_id, conditions: -> { where(deleted_at: nil) }, message: "is already in use" }, allow_blank: true

  belongs_to :organization, foreign_key: :org_id, inverse_of: :users
  normalizes :email_address, with: ->(e) { e.strip.downcase }
  normalizes :phone_number, with: ->(phone) { PhoneNumber.normalize(phone) }

  def store_team?
    role.in?(STORE_TEAM_ROLES)
  end

  def store_team_of?(store)
    store_team? && store.present? && org_id == store.id
  end

  def owner_of?(store)
    owner? && store.present? && org_id == store.id
  end

  def invitation_pending?
    invited_at.present? && invitation_accepted_at.nil?
  end

  # True when no other active owner would be left if this account stopped being one. Locks the
  # store's row so two owners demoting each other at the same moment can't both succeed.
  def last_owner?
    return false unless role_in_database == "owner" && deleted_at_in_database.nil?

    Organization.lock.find(org_id)
    User.active.owner.where(org_id: org_id).where.not(id: id).none?
  end

  # The store's guest-checkout account, created on its first guest order.
  def self.guest_checkout_for!(organization)
    find_or_create_by!(email_address: "#{GUEST_CHECKOUT_EMAIL_PREFIX}#{organization.slug}@example.local", org_id: organization.id) do |user|
      user.creating_guest_checkout_account = true
      user.password = user.password_confirmation = SecureRandom.hex(16)
      user.role = :customer
      user.organization = organization
      user.name = "#{organization.name} Guest Checkout"
    end
  end

  attr_writer :creating_guest_checkout_account

  def guest?
    email_address.to_s.start_with?(GUEST_CHECKOUT_EMAIL_PREFIX)
  end

  def deleted?
    deleted_at.present?
  end

  def email_verified?
    email_verified_at.present?
  end

  def generate_email_verification_token!
    raw_token = SecureRandom.urlsafe_base64(32)
    digest = Digest::SHA256.hexdigest(raw_token)
    update_columns( # rubocop:disable Rails/SkipsModelValidations -- token bookkeeping only
      email_verification_token_digest: digest,
      email_verification_sent_at: Time.current
    )
    raw_token
  end

  def can_resend_verification?
    return true if email_verification_sent_at.nil?

    email_verification_sent_at < 2.minutes.ago
  end

  def self.verify_email_with_token(raw_token, expected_org_id = nil)
    return { success: false, error: "Token is required" } if raw_token.blank?

    digest = Digest::SHA256.hexdigest(raw_token.to_s.strip)
    transaction do
      user = where(email_verification_token_digest: digest).lock("FOR UPDATE").first
      return { success: false, error: "Invalid verification token" } unless user

      if expected_org_id.present? && user.org_id != expected_org_id
        return { success: false, error: "Invalid verification token" }
      end

      if user.email_verification_sent_at.present? && user.email_verification_sent_at < 24.hours.ago
        return { success: false, error: "Verification token has expired" }
      end

      user.update!(
        email_verified_at: Time.current,
        email_verification_token_digest: nil,
        email_verification_sent_at: nil
      )

      { success: true, user: user }
    end
  end

  def change_password!(current_password:, new_password:, new_password_confirmation:)
    unless authenticate(current_password)
      errors.add(:current_password, "is incorrect")
      return false
    end

    if current_password == new_password
      errors.add(:password, "must be different from current password")
      return false
    end

    self.password = new_password
    self.password_confirmation = new_password_confirmation
    self.password_changed_at = Time.current

    if save
      UserSession.revoke_all_for!(self)
      true
    else
      false
    end
  end

  def anonymize_and_delete!(current_password)
    return true if deleted?

    unless authenticate(current_password)
      errors.add(:password, "is incorrect")
      return false
    end

    anonymize_account!
  end

  # The same removal without asking for the account's password: the owner deleting a customer.
  def anonymize_account!
    return true if deleted?
    if guest?
      # Every guest order belongs to this account; anonymizing it would wipe them all.
      errors.add(:base, "The guest checkout account can't be deleted.")
      return false
    end

    original_email = email_address
    original_phone = phone_number

    transaction do
      if last_owner?
        errors.add(:base, "You're the store's only owner. Make someone else an owner before deleting your account.")
        raise ActiveRecord::Rollback
      end

      # 1. Destroy transient user shopping data, address book entries, and user reviews
      cart&.destroy
      addresses.destroy_all
      reviews.find_each(&:destroy)
      ReviewReport.where(user_id: id).delete_all
      wishlist_items.delete_all
      stock_alerts.delete_all

      # 2. Revoke active JWT user sessions and scrub identifying telemetry
      UserSession.revoke_all_for!(self, scrub: true)

      # 3. Anonymize personal identifiable information in historical order snapshots
      #    and customer order returns while preserving financial and tax audit fields
      orders.find_each(&:anonymize_customer_pii!)
      OrderReturn.where(user_id: id).update_all(reason: "Return requested by customer", admin_notes: "[REDACTED]") # rubocop:disable Rails/SkipsModelValidations -- anonymising returns in one statement

      # 4. Scrub direct notification delivery records
      NotificationDelivery.where(record_type: "User", record_id: id).update_all(recipient: "anonymized@deleted.local") # rubocop:disable Rails/SkipsModelValidations -- anonymising delivery records in one statement
      if original_email.present?
        NotificationDelivery.where(recipient: original_email).update_all(recipient: "anonymized@deleted.local") # rubocop:disable Rails/SkipsModelValidations -- anonymising delivery records in one statement
      end
      if original_phone.present?
        NotificationDelivery.where(recipient: original_phone).update_all(recipient: "anonymized@deleted.local") # rubocop:disable Rails/SkipsModelValidations -- anonymising delivery records in one statement
      end

      # 5. Anonymize user record while preserving referential integrity for orders
      random_suffix = SecureRandom.hex(6)
      self.email_address = "deleted-user-#{id}-#{random_suffix}@anonymized.local"
      self.name = "Deleted User"
      self.phone_number = nil
      self.password = SecureRandom.hex(32)
      self.password_confirmation = self.password
      self.deleted_at = Time.current
      self.password_changed_at = Time.current
      self.email_verification_token_digest = nil
      self.email_verified_at = nil

      save!(validate: false)
    end
    return false if errors.any?

    Rails.logger.info("[UserAccount] Account #{id} successfully anonymized and deleted with order snapshots sanitized.")
    true
  end

  private

  def guest_checkout_address_reserved
    return unless guest? && !@creating_guest_checkout_account

    errors.add(:email_address, "is reserved")
  end

  def store_keeps_an_owner
    leaving = will_save_change_to_role? || (will_save_change_to_deleted_at? && deleted_at.present?)
    return unless leaving && last_owner?

    errors.add(:role, "can't be changed: the store must always have an owner")
  end

  def ensure_not_last_owner
    return unless last_owner?

    errors.add(:base, "The store's only owner can't be deleted")
    throw :abort
  end
end
