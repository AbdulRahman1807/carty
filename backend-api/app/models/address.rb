# app/models/address.rb
# frozen_string_literal: true

class Address < ApplicationRecord
  ADDRESS_TYPES = %w[shipping billing].freeze

  belongs_to :organization, foreign_key: :org_id, inverse_of: :addresses
  belongs_to :user

  before_validation :assign_org_id, on: :create
  before_validation :normalize_fields
  before_save :ensure_single_default

  validates :full_name, presence: true, length: { maximum: 100 }
  validates :phone_number, presence: true
  validates :address_line_1, presence: true, length: { maximum: 255 }
  validates :address_line_2, length: { maximum: 255 }, allow_blank: true
  validates :city, presence: true, length: { maximum: 100 }
  validates :state, presence: true, length: { maximum: 100 }, if: :subdivision_required?
  validates :postal_code, presence: true, if: :postal_required?
  validates :country, presence: true, length: { maximum: 50 }
  validates :address_type, presence: true, inclusion: { in: ADDRESS_TYPES }

  validate :validate_postal_code_format
  validate :validate_phone_number_format
  validate :validate_serviceable_postal_code

  scope :shipping, -> { where(address_type: "shipping") }
  scope :billing, -> { where(address_type: "billing") }
  scope :default_first, -> { order(is_default: :desc, updated_at: :desc) }

  def make_default!
    user.with_lock do
      # Re-read under the lock: another request may have cleared this address's default since it
      # was loaded, and update! would then see nothing to change and write nothing.
      lock!
      user.addresses.where(address_type: address_type).where.not(id: id).update_all(is_default: false) # rubocop:disable Rails/SkipsModelValidations -- one statement clears the other defaults
      update!(is_default: true)
    end
  end

  def to_order_snapshot
    {
      full_name: full_name,
      phone: phone_number,
      address: [address_line_1, address_line_2].compact_blank.join(", "),
      address_line_1: address_line_1,
      address_line_2: address_line_2,
      city: city,
      state: state,
      zip_code: postal_code,
      postal_code: postal_code,
      country: country,
    }.tap do |snap|
      snap[:landmark] = landmark if respond_to?(:landmark) && landmark.present?
    end.stringify_keys
  end

  private

  def assign_org_id
    self.org_id ||= user&.org_id
  end

  def normalize_fields
    if phone_number.present?
      has_plus = phone_number.to_s.strip.start_with?("+")
      digits = phone_number.to_s.gsub(/\D/, "")
      self.phone_number = has_plus ? "+#{digits}" : digits
    end
    self.postal_code = postal_code.to_s.strip.presence
    self.city = city.to_s.strip if city.present?
    self.state = state.to_s.strip.presence
    self.country = country.to_s.strip.upcase.presence || "IN"
    self.address_type = address_type.to_s.strip.downcase.presence || "shipping"
  end

  def subdivision_required?
    country_code = country.presence || "IN"
    AddressMetadata.for_country(country_code)[:subdivision_required]
  end

  def postal_required?
    country_code = country.presence || "IN"
    AddressMetadata.for_country(country_code)[:postal_required]
  end

  def validate_postal_code_format
    return if postal_code.blank?

    country_code = country.presence || "IN"
    unless AddressMetadata.postal_valid?(country_code, postal_code)
      if country_code == "IN"
        errors.add(:postal_code, "must be a valid 6-digit Indian postal code")
      else
        label = AddressMetadata.for_country(country_code)[:postal_label] || "postal code"
        errors.add(:postal_code, "is not a valid #{label}")
      end
    end
  end

  def validate_phone_number_format
    return if phone_number.blank?

    country_code = country.presence || "IN"
    unless AddressMetadata.phone_valid?(country_code, phone_number)
      if country_code == "IN"
        errors.add(:phone_number, "must be a valid 10-digit Indian mobile number")
      else
        errors.add(:phone_number, "is not a valid phone number")
      end
    end
  end

  def validate_serviceable_postal_code
    return unless country == "IN" && postal_code.present?

    svc = ShippingCalculator.serviceability({ "zip_code" => postal_code, "country" => country })
    unless svc[:serviceable]
      errors.add(:postal_code, svc[:error_message] || "is not serviceable for delivery")
    end
  end

  def ensure_single_default
    return unless is_default? && (is_default_changed? || new_record?)

    # Atomically unset any existing default for this user and address_type
    user.with_lock do
      user.addresses.where(address_type: address_type).where.not(id: id).update_all(is_default: false) # rubocop:disable Rails/SkipsModelValidations -- one statement clears the other defaults
    end
  end
end
