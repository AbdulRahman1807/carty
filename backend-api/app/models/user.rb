class User < ApplicationRecord
  has_secure_password
  generates_token_for :password_reset, expires_in: 15.minutes do
    password_salt&.last(10)
  end
  has_many :addresses, dependent: :destroy
  has_many :sessions, dependent: :destroy
  has_many :orders, dependent: :restrict_with_error
  has_many :coupon_redemptions, dependent: :destroy
  has_many :reviews, dependent: :destroy
  has_one :cart, dependent: :destroy

  scope :active, -> { where(deleted_at: nil) }

  enum :role, {
    admin: "admin",
    manager: "manager",
    user: "user",
    customer: "customer"
  }

  validates :role, inclusion: { in: roles.keys }
  validates :password, length: { minimum: 8 }, if: -> { new_record? || !password.nil? }
  validates :email_address, uniqueness: { scope: :org_id, conditions: -> { where(deleted_at: nil) }, message: "is already in use" }
  validates :phone_number, uniqueness: { scope: :org_id, conditions: -> { where(deleted_at: nil) }, message: "is already in use" }, allow_blank: true

  belongs_to :organization, foreign_key: :org_id
  normalizes :email_address, with: ->(e) { e.strip.downcase }
  normalizes :phone_number, with: ->(phone) { phone.to_s.gsub(/\D/, "") }

  def guest?
    email_address.to_s.start_with?("guest-orders+")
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
    update_columns(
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
      user_sessions = UserSession.where(user_id: id)
      user_sessions.update_all(revoked_at: Time.current) if user_sessions.exists?
      true
    else
      false
    end
  end

  def anonymize_and_delete!(current_password)
    unless authenticate(current_password)
      errors.add(:password, "is incorrect")
      return false
    end

    transaction do
      cart&.destroy
      addresses.destroy_all

      user_sessions = UserSession.where(user_id: id)
      user_sessions.update_all(revoked_at: Time.current) if user_sessions.exists?

      random_suffix = SecureRandom.hex(6)
      self.email_address = "deleted-user-#{id}-#{random_suffix}@anonymized.local"
      self.name = "Deleted User"
      self.phone_number = nil
      self.password = SecureRandom.hex(32)
      self.password_confirmation = self.password
      self.deleted_at = Time.current
      self.password_changed_at = Time.current
      self.email_verification_token_digest = nil

      save!(validate: false)
    end
    true
  end
end



