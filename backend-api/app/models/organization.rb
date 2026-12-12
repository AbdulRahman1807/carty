# app/models/organization.rb
# frozen_string_literal: true

# The store this deployment serves (the table is organizations; Store is an alias): its name and
# address, whether it is open (draft or published), its team, catalogue and orders.
#
# What the store is configured with lives in two JSON documents, each with its own class:
#   storefront_config  StorefrontConfig (look, contact and legal details), checked by StorefrontConfigValidator
#   business_settings  BusinessSettings (shipping, tax, invoicing, returns), checked by BusinessSettingsValidator
#
# What stays here is what combines both (support_email, order_notification_recipients) and what
# the store itself owns (its logo and favicon). The payload for the public storefront is
# PublicStorefrontConfig; the seller on a tax invoice is InvoiceSeller.
class Organization < ApplicationRecord
  has_many :orders, foreign_key: :org_id, dependent: :restrict_with_error, inverse_of: :organization
  has_many :users, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :categories, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :product_fields, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :products, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :coupons, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :reviews, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :addresses, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :collections, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :banners, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :announcements, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :store_pages, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :homepage_sections, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization

  # Uploaded in Settings › Store details (StorefrontsController#attach_branding). Served in
  # responsive sizes through ResponsiveImage; they replace logo_url/favicon_url when present.
  has_one_attached :logo
  has_one_attached :favicon

  class StoreNotProvisioned < StandardError; end

  STATUSES = %w[draft published].freeze
  SLUG_REGEX = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/
  RESERVED_SLUGS = %w[www api app admin mail localhost test static assets ingress system superadmin].freeze

  include AASM
  include StatusLifecycle

  # The store's launch state (AASM on status; change it through these events, see
  # StatusLifecycle). New stores start as drafts behind a "coming soon" page; the owner
  # publishes once the legal details are in, and can take the store back to draft. Both are
  # safe to repeat. (Turning a store off entirely is is_active, not a status.)
  aasm column: :status, whiny_transitions: true, whiny_persistence: true, create_scopes: false do
    state :draft, initial: true
    state :published

    event :publish do
      transitions from: %i[draft published], to: :published
    end

    event :unpublish do
      transitions from: %i[published draft], to: :draft
    end
  end

  validates :name, presence: true, length: { minimum: 2, maximum: 100 }
  validates :slug, presence: true,
                   length: { minimum: 3, maximum: 63 },
                   format: { with: SLUG_REGEX, message: "must contain only lowercase letters, numbers, and single hyphens" },
                   uniqueness: { case_sensitive: false }
  validates :status, inclusion: { in: STATUSES }

  before_validation :normalize_slug
  before_validation :sanitize_storefront_config
  before_validation :normalize_business_settings
  validate :slug_not_reserved
  validates_with StorefrontConfigValidator
  validates_with BusinessSettingsValidator

  # The one store this deployment serves: STORE_SLUG (default "carty"). Never created on read: a
  # missing store is a provisioning mistake, so it raises. `bin/rails store:setup` creates it.
  def self.current_store
    find_by(slug: deployment_slug) ||
      raise(StoreNotProvisioned, "No store with slug \"#{deployment_slug}\". Run `bin/rails store:setup` (STORE_SLUG=#{deployment_slug}).")
  end

  # Creates this deployment's store if it doesn't exist (store:setup, db:seed). A new store starts
  # as a draft and opens when the owner publishes it.
  def self.provision!
    find_or_create_by!(slug: deployment_slug) do |store|
      store.name = ENV.fetch("STORE_NAME", "Carty").presence || "Carty"
      store.is_active = true
      store.status = "draft"
    end
  end

  def self.deployment_slug
    ENV.fetch("STORE_SLUG", "carty").presence || "carty"
  end

  # Reading the two documents (see StorefrontConfig and BusinessSettings).
  delegate :support_email, :missing_legal_disclosures, to: :storefront
  delegate :review_requests_enabled?, to: :business

  # The storefront configuration with the defaults and fallbacks applied.
  def effective_storefront_config
    storefront.effective
  end

  # The business settings with the defaults applied.
  def effective_business_settings
    business.effective
  end

  # Who gets the store's staff emails (new orders, payments needing review, return requests):
  # the configured order notification emails, else the support email. Empty when neither is set.
  def order_notification_recipients
    configured = Array(effective_business_settings["order_notification_emails"]).filter_map { |e| e.to_s.strip.downcase.presence }.uniq
    configured.presence || [support_email].compact
  end

  def legal_disclosures_configured?
    missing_legal_disclosures.empty?
  end

  # The uploaded logo in responsive sizes (ResponsiveImage JSON), or nil.
  def logo_image
    ResponsiveImage.new(logo.attachment, :logo).as_json if logo.attached?
  end

  # PNG icons made from the uploaded favicon: 32px for browser tabs, 180px for iOS home screens.
  def favicon_urls
    return unless favicon.attached?

    icon = ResponsiveImage.new(favicon.attachment, :favicon)
    { icon: icon.version_url(32, :png), apple_touch_icon: icon.version_url(180, :png), large: icon.version_url(512, :png) }
  end

  private

  # Built on every call, never kept: the documents change whenever an attribute is assigned.
  def storefront
    StorefrontConfig.new(storefront_config, organization_name: name)
  end

  def business
    BusinessSettings.new(business_settings)
  end

  def normalize_slug
    self.slug = slug.to_s.strip.downcase if slug.present?
  end

  def slug_not_reserved
    return if slug.blank?
    if RESERVED_SLUGS.include?(slug)
      errors.add(:slug, "is reserved and cannot be used as a store slug")
    end
  end

  def sanitize_storefront_config
    StorefrontConfig.sanitize!(storefront_config)
  end

  def normalize_business_settings
    self.business_settings = BusinessSettings.normalize(business_settings)
  end
end
