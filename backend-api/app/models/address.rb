# app/models/address.rb
# frozen_string_literal: true

class Address < ApplicationRecord
  ADDRESS_TYPES = %w[shipping billing].freeze

  belongs_to :organization, foreign_key: :org_id
  belongs_to :user

  before_validation :assign_org_id, on: :create
  before_validation :normalize_fields
  before_save :ensure_single_default

  validates :full_name, presence: true, length: { maximum: 100 }
  validates :phone_number, presence: true
  validates :address_line_1, presence: true, length: { maximum: 255 }
  validates :address_line_2, length: { maximum: 255 }, allow_blank: true
  validates :city, presence: true, length: { maximum: 100 }
  validates :state, presence: true, length: { maximum: 100 }
  validates :postal_code, presence: true, format: {
    with: /\A[1-9]\d{5}\z/,
    message: "must be a valid 6-digit Indian postal code"
  }
  validates :country, presence: true, length: { maximum: 50 }
  validates :address_type, presence: true, inclusion: { in: ADDRESS_TYPES }
  validates :org_id, presence: true
  validate :validate_serviceable_postal_code

  scope :shipping, -> { where(address_type: "shipping") }
  scope :billing, -> { where(address_type: "billing") }
  scope :default_first, -> { order(is_default: :desc, updated_at: :desc) }

  def make_default!
    user.with_lock do
      user.addresses.where(address_type: address_type).where.not(id: id).update_all(is_default: false)
      update!(is_default: true)
    end
  end

  def to_order_snapshot
    {
      full_name: full_name,
      phone: phone_number,
      address: [address_line_1, address_line_2].compact.reject(&:blank?).join(", "),
      city: city,
      state: state,
      zip_code: postal_code,
      country: country
    }.stringify_keys
  end

  private

  def assign_org_id
    self.org_id ||= user&.org_id
  end

  def normalize_fields
    self.phone_number = phone_number.to_s.gsub(/\D/, "") if phone_number.present?
    self.postal_code = postal_code.to_s.strip if postal_code.present?
    self.city = city.to_s.strip if city.present?
    self.state = state.to_s.strip if state.present?
    self.country = country.to_s.strip.presence || "IN"
    self.address_type = address_type.to_s.strip.downcase.presence || "shipping"
  end

  def validate_serviceable_postal_code
    return if postal_code.blank?

    svc = ShippingCalculator.serviceability({ "zip_code" => postal_code })
    unless svc[:serviceable]
      errors.add(:postal_code, svc[:error_message] || "is not serviceable for delivery")
    end
  end

  def ensure_single_default
    return unless is_default? && (is_default_changed? || new_record?)

    # Atomically unset any existing default for this user and address_type
    user.with_lock do
      user.addresses.where(address_type: address_type).where.not(id: id).update_all(is_default: false)
    end
  end
end
