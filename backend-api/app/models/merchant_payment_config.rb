# frozen_string_literal: true

# app/models/merchant_payment_config.rb
# Encrypted merchant payment gateway credentials scoped strictly to an organization.
class MerchantPaymentConfig < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id

  encrypts :key_secret
  encrypts :webhook_secret

  PROVIDERS = %w[razorpay].freeze
  ENVIRONMENTS = %w[production test development].freeze

  validates :provider, presence: true, inclusion: { in: PROVIDERS }
  validates :key_id, presence: true
  validates :key_secret, presence: true, on: :create
  validates :webhook_secret, presence: true, on: :create
  validates :environment, inclusion: { in: ENVIRONMENTS }
  validates :version, numericality: { greater_than_or_equal_to: 1 }

  scope :active, -> { where(is_active: true) }
  scope :archived, -> { where(is_active: false) }

  # Safe audit mask: Reveals prefix and suffix only for dashboard display and log sanity
  def masked_key_id
    return nil if key_id.blank?
    key_id.length > 8 ? "#{key_id[0..7]}...#{key_id[-4..]}" : "********"
  end

  # Revoke this credential set immediately, preventing further checkout creation
  def revoke!
    update!(is_active: false, revoked_at: Time.current)
  end

  # Safe atomic rotation: Archives current active config and inserts successor version
  def self.rotate!(organization:, provider: "razorpay", key_id:, key_secret:, webhook_secret:, environment: "production")
    transaction do
      existing = active.find_by(organization: organization, provider: provider)
      next_version = 1

      if existing
        next_version = existing.version + 1
        existing.update!(is_active: false, archived_at: Time.current)
      end

      create!(
        organization: organization,
        provider: provider,
        key_id: key_id,
        key_secret: key_secret,
        webhook_secret: webhook_secret,
        environment: environment,
        version: next_version,
        is_active: true
      )
    end
  end

  # Security policy: Raw secrets are never included in JSON serialization
  def as_json(options = {})
    super(options.reverse_merge(
      except: %i[key_secret webhook_secret],
      methods: %i[masked_key_id]
    ))
  end
end
