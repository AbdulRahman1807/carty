# app/models/organization.rb
# frozen_string_literal: true

class Organization < ApplicationRecord
  has_many :orders, foreign_key: :org_id, dependent: :restrict_with_error, inverse_of: :organization
  has_many :users, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
  has_many :categories, foreign_key: :org_id, dependent: :destroy, inverse_of: :organization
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

  class StoreNotProvisioned < StandardError; end

  HEX_COLOR_REGEX = /\A#(?:[0-9a-fA-F]{3}){1,2}\z/
  SAFE_URL_REGEX = /\A(?:https?:\/\/|\/)[^\s"'>]+\z/i
  SAFE_PATH_REGEX = /\A\/[^\s"'>]*\z/

  ALLOWED_THEMES = %w[modern classic minimal vibrant].freeze
  ALLOWED_FONTS = %w[Inter Outfit Roboto Poppins Playfair\ Display].freeze
  ALLOWED_HEADING_FONTS = %w[Outfit Inter Playfair\ Display Poppins Roboto].freeze
  ALLOWED_BANNER_STYLES = %w[standard hero_split minimal].freeze
  ALLOWED_GRID_COLUMNS = [3, 4].freeze

  ALLOWED_ENTITY_STRUCTURES = %w[
    sole_proprietorship
    partnership
    limited_liability_partnership
    private_limited_company
    public_limited_company
    other
  ].freeze

  CIN_REGEX = /\A[L|U][0-9]{5}[A-Z]{2}[0-9]{4}[A-Z]{3}[0-9]{6}\z/
  LLPIN_REGEX = /\A(?:[A-Z]{3}-[0-9]{4}|[A-Z0-9]{7,8})\z/
  GSTIN_REGEX = /\A[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}\z/

  DEFAULT_STOREFRONT_CONFIG = {
    "store_name" => nil,
    "tagline" => "Modern Fashion and Lifestyle",
    # Left empty rather than filled with stock copy: it is the store's search description.
    "description" => "",
    "logo_url" => "/logo.svg",
    "favicon_url" => "/favicon.ico",
    "theme" => "modern",
    "colors" => {
      "primary" => "#7c3aed",
      "accent" => "#ec4899",
      "secondary" => "#14b8a6",
      "neutral" => "#171717",
    },
    "typography" => {
      "font_family" => "Inter",
      "heading_font" => "Outfit",
    },
    # What the homepage shows is arranged by the team in Admin › Online store (HomepageSection).
    "layout" => {
      "banner_style" => "standard",
      "product_grid_columns" => 4,
    },
    "contact" => {
      "email" => nil,
      "phone" => nil,
      "address" => nil,
    },
    "legal" => {
      "legal_entity_name" => nil,
      "entity_structure" => "sole_proprietorship",
      "registration_number" => nil,
      "gstin" => nil,
      "gst_exempt" => false,
      "registered_address" => nil,
      "customer_support_email" => nil,
      "customer_support_phone" => nil,
      "grievance_officer" => {
        "name" => nil,
        "designation" => "Grievance Officer",
        "email" => nil,
        "phone" => nil,
        "address" => nil,
      },
    },
    "social_links" => {
      "facebook" => nil,
      "twitter" => nil,
      "instagram" => nil,
      "linkedin" => nil,
    },
    "navigation" => [
      { "label" => "Home", "path" => "/" },
      { "label" => "Products", "path" => "/products" },
    ],
    "footer" => {
      "about_text" => nil,
      "copyright_text" => nil,
      "quick_links" => [
        { "label" => "Home", "path" => "/" },
        { "label" => "Products", "path" => "/products" },
        { "label" => "Shopping Cart", "path" => "/cart" },
      ],
      "customer_service_links" => [
        { "label" => "Contact Us", "path" => "/contact" },
        { "label" => "Shipping Info", "path" => "/shipping" },
        { "label" => "Returns", "path" => "/returns" },
      ],
    },
  }.freeze

  # PIN codes the store can't deliver to: each entry is a whole PIN or the start of one (3 to 6 digits).
  MAX_UNSERVICEABLE_PINCODES = 500

  DEFAULT_BUSINESS_SETTINGS = {
    "shipping_flat_rate" => 50.00,
    "free_shipping_threshold" => 999.00,
    "remote_surcharge" => 100.00,
    "tax_rate" => 0.18,
    "prices_include_tax" => true,
    "gst_state" => nil,
    "shipping_tax_method" => "highest_rate",
    "invoice_prefix" => "INV",
    "credit_note_prefix" => "CN",
    "auto_refund_duplicate_payments" => false,
    "return_window_days" => 14,
    # Cash on delivery (CashOnDelivery): off until the store turns it on; the largest order
    # total it will send unpaid, nil for no limit.
    "cod_enabled" => false,
    "cod_max_order_value" => nil,
    # Staff who receive new-order, payment-review and return emails (up to 5 addresses).
    # Empty means the store's support email is used.
    "order_notification_emails" => [],
    # Ask each customer to review their order once it has been delivered (ReviewRequestJob): on
    # unless the store turns it off.
    "review_requests_enabled" => true,
  }.freeze

  STATUSES = %w[draft published].freeze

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
  MAX_ORDER_NOTIFICATION_EMAILS = 5
  SLUG_REGEX = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/
  RESERVED_SLUGS = %w[www api app admin mail localhost test static assets ingress system superadmin].freeze

  validates :name, presence: true, length: { minimum: 2, maximum: 100 }
  validates :slug, presence: true,
                   length: { minimum: 3, maximum: 63 },
                   format: { with: SLUG_REGEX, message: "must contain only lowercase letters, numbers, and single hyphens" },
                   uniqueness: { case_sensitive: false }
  validates :status, inclusion: { in: STATUSES }

  before_validation :normalize_slug
  before_validation :sanitize_configurations
  before_validation :normalize_review_requests_setting
  validate :slug_not_reserved
  validate :validate_storefront_config
  validate :validate_business_settings

  def effective_storefront_config
    base = deep_dup(DEFAULT_STOREFRONT_CONFIG)
    overrides = storefront_config.is_a?(Hash) ? storefront_config : {}
    merged = deep_merge(base, overrides)

    merged["store_name"] = name if merged["store_name"].blank?
    if merged.dig("footer", "copyright_text").blank?
      merged["footer"] ||= {}
      merged["footer"]["copyright_text"] = "© #{Time.current.year} #{name}. All rights reserved."
    end

    if merged["legal"].is_a?(Hash)
      legal = merged["legal"]
      legal["legal_entity_name"] = merged["store_name"] || name if legal["legal_entity_name"].blank?
      legal["registered_address"] = merged.dig("contact", "address") if legal["registered_address"].blank?
      legal["customer_support_email"] = merged.dig("contact", "email") if legal["customer_support_email"].blank?
      legal["customer_support_phone"] = merged.dig("contact", "phone") if legal["customer_support_phone"].blank?
      if legal["grievance_officer"].is_a?(Hash)
        legal["grievance_officer"]["email"] = legal["customer_support_email"] if legal["grievance_officer"]["email"].blank?
        legal["grievance_officer"]["address"] = legal["registered_address"] if legal["grievance_officer"]["address"].blank?
        legal["grievance_officer"]["phone"] = legal["customer_support_phone"] if legal["grievance_officer"]["phone"].blank?
      end

      # One set of contact details: if only the legal customer-care fields are filled in, the
      # storefront's public contact (footer, Contact Us) uses them too, and vice versa above.
      merged["contact"] = {} unless merged["contact"].is_a?(Hash)
      contact = merged["contact"]
      contact["email"] = legal["customer_support_email"] if contact["email"].blank?
      contact["phone"] = legal["customer_support_phone"] if contact["phone"].blank?
      contact["address"] = legal["registered_address"] if contact["address"].blank?
    end

    merged
  end

  def effective_business_settings
    base = deep_dup(DEFAULT_BUSINESS_SETTINGS)
    overrides = business_settings.is_a?(Hash) ? business_settings : {}
    deep_merge(base, overrides)
  end

  # Whether delivered orders are emailed a request to review them. On unless the store turned it off.
  def review_requests_enabled?
    ActiveModel::Type::Boolean.new.cast(effective_business_settings.fetch("review_requests_enabled", true)) != false
  end

  # The setting is saved as a real boolean, whatever a client sent ("0", "no", "off" and "f" are off),
  # so the job's database query and review_requests_enabled? can't disagree.
  def normalize_review_requests_setting
    return unless business_settings.is_a?(Hash) && business_settings.key?("review_requests_enabled")

    self.business_settings = business_settings.merge("review_requests_enabled" => ActiveModel::Type::Boolean.new.cast(business_settings["review_requests_enabled"]) != false)
  end

  # Who gets the store's staff emails (new orders, payments needing review, return requests):
  # the configured order notification emails, else the support email. Empty when neither is set.
  def order_notification_recipients
    configured = Array(effective_business_settings["order_notification_emails"]).filter_map { |e| e.to_s.strip.downcase.presence }.uniq
    configured.presence || [support_email].compact
  end

  # Where customers should write to: the legal customer-support email, else the public
  # contact email. nil when the store hasn't set either.
  def support_email
    eff = effective_storefront_config
    legal = eff["legal"].is_a?(Hash) ? eff["legal"] : {}
    contact = eff["contact"].is_a?(Hash) ? eff["contact"] : {}
    (legal["customer_support_email"].presence || contact["email"].presence)&.strip
  end

  # The seller as printed on a GST tax invoice (TaxInvoicePdf). Order saves this when it issues the
  # invoice, so an issued invoice keeps the details it was issued with.
  def invoice_seller_details
    config = effective_storefront_config
    legal = config["legal"].is_a?(Hash) ? config["legal"] : {}
    gstin = GstCalculator.gstin(self).presence
    gstin = nil if gstin && GstCalculator.demo_gstin?(gstin) && !GstCalculator.demo_gstin_allowed?
    state = GstCalculator.seller_state(self)
    {
      "legal_name" => legal["legal_entity_name"].presence || name,
      "store_name" => config["store_name"].presence || name,
      "address" => legal["registered_address"].presence,
      "gstin" => gstin,
      "state" => state,
      "state_code" => GstCalculator.state_code(state),
      "gst_exempt" => GstCalculator.gst_exempt?(self),
      "email" => support_email,
      "phone" => legal["customer_support_phone"].presence,
    }
  end

  def legal_disclosures_configured?
    missing_legal_disclosures.empty?
  end

  def missing_legal_disclosures
    eff = effective_storefront_config
    legal = eff["legal"].is_a?(Hash) ? eff["legal"] : {}
    contact = eff["contact"].is_a?(Hash) ? eff["contact"] : {}
    gov = legal["grievance_officer"].is_a?(Hash) ? legal["grievance_officer"] : {}
    raw_legal = storefront_config.is_a?(Hash) && storefront_config["legal"].is_a?(Hash) ? storefront_config["legal"] : {}

    missing = []
    missing << "legal_entity_name" if raw_legal["legal_entity_name"].blank? && legal["legal_entity_name"].blank?
    missing << "registered_address" if (legal["registered_address"].presence || contact["address"].presence).blank?

    has_support = legal["customer_support_email"].present? || contact["email"].present? ||
                  legal["customer_support_phone"].present? || contact["phone"].present?
    missing << "customer_support_contact" unless has_support

    missing << "grievance_officer_name" if gov["name"].blank?
    missing << "grievance_officer_email" if gov["email"].blank? && legal["customer_support_email"].blank? && contact["email"].blank?

    case legal["entity_structure"].to_s
    when "private_limited_company", "public_limited_company"
      missing << "cin" if legal["registration_number"].blank?
    when "limited_liability_partnership"
      missing << "llpin" if legal["registration_number"].blank?
    end

    missing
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

  # What a draft store shows the public on its "coming soon" page: who the store is and how it
  # looks, nothing about its catalogue, policies or settings.
  def coming_soon_storefront_config
    eff_store = effective_storefront_config
    logo = logo_image
    icons = favicon_urls
    {
      store_name: eff_store["store_name"] || name,
      site_url: Rails.configuration.client_url.to_s.chomp("/"),
      status: status,
      tagline: eff_store["tagline"],
      logo_url: logo ? logo[:url] : eff_store["logo_url"],
      logo: logo,
      favicon_url: icons ? icons[:icon] : eff_store["favicon_url"],
      apple_touch_icon_url: icons&.dig(:apple_touch_icon),
      theme: eff_store["theme"],
      colors: eff_store["colors"],
      typography: eff_store["typography"],
    }
  end

  def public_storefront_config
    eff_store = effective_storefront_config
    eff_biz = effective_business_settings
    logo = logo_image
    icons = favicon_urls

    {
      store_name: eff_store["store_name"] || name,
      slug: slug,
      # The storefront's public address, for canonical links and share previews.
      site_url: Rails.configuration.client_url.to_s.chomp("/"),
      status: status,
      ai_enabled: (defined?(::Ai) && ::Ai.respond_to?(:enabled?) ? ::Ai.enabled? : false),
      tagline: eff_store["tagline"],
      description: eff_store["description"],
      logo_url: logo ? logo[:url] : eff_store["logo_url"],
      logo: logo,
      favicon_url: icons ? icons[:icon] : eff_store["favicon_url"],
      apple_touch_icon_url: icons&.dig(:apple_touch_icon),
      theme: eff_store["theme"],
      colors: eff_store["colors"],
      typography: eff_store["typography"],
      layout: eff_store["layout"],
      contact: eff_store["contact"],
      social_links: eff_store["social_links"],
      navigation: eff_store["navigation"],
      legal: eff_store["legal"],
      legal_disclosures_configured: legal_disclosures_configured?,
      missing_legal_disclosures: missing_legal_disclosures,
      # Which of the store's own pages (About, FAQ) have something to show, for links and the sitemap.
      pages: StorePage.published_for(id),
      announcement: (current = Announcement.current(id)) && AnnouncementBlueprint.render_as_hash(current),
      policies: {
        free_shipping_threshold: decimal_setting(eff_biz["free_shipping_threshold"]),
        shipping_flat_rate: decimal_setting(eff_biz["shipping_flat_rate"]),
        tax_rate: decimal_setting(eff_biz["tax_rate"]),
        prices_include_tax: eff_biz["prices_include_tax"].nil? ? true : ActiveModel::Type::Boolean.new.cast(eff_biz["prices_include_tax"]),
        return_window_days: eff_biz["return_window_days"].to_i,
        cash_on_delivery: CashOnDelivery.enabled?(self),
        cod_max_order_value: (decimal_setting(eff_biz["cod_max_order_value"]) if eff_biz["cod_max_order_value"].present?),
      },
    }
  end

  private

  # A numeric store setting (an amount or a rate) as BigDecimal; unset or unreadable is zero.
  def decimal_setting(value)
    BigDecimal(value.to_s, exception: false) || BigDecimal("0")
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

  def sanitize_configurations
    return unless storefront_config.is_a?(Hash)

    # Sanitize string fields
    %w[store_name tagline description].each do |field|
      if storefront_config[field].is_a?(String)
        storefront_config[field] = ActionController::Base.helpers.strip_tags(storefront_config[field]).strip
      end
    end

    # Normalize colors
    if storefront_config["colors"].is_a?(Hash)
      storefront_config["colors"].each do |k, v|
        storefront_config["colors"][k] = v.to_s.strip.downcase if v.is_a?(String)
      end
    end

    # Sanitize contact fields
    if storefront_config["contact"].is_a?(Hash)
      %w[email phone address].each do |field|
        if storefront_config["contact"][field].is_a?(String)
          storefront_config["contact"][field] = ActionController::Base.helpers.strip_tags(storefront_config["contact"][field]).strip
        end
      end
    end

    # Sanitize legal fields
    if storefront_config["legal"].is_a?(Hash)
      legal = storefront_config["legal"]
      %w[legal_entity_name registered_address customer_support_email customer_support_phone].each do |field|
        if legal[field].is_a?(String)
          legal[field] = ActionController::Base.helpers.strip_tags(legal[field]).strip
        end
      end
      if legal["registration_number"].is_a?(String)
        legal["registration_number"] = ActionController::Base.helpers.strip_tags(legal["registration_number"]).strip.upcase
      end
      if legal["gstin"].is_a?(String)
        legal["gstin"] = ActionController::Base.helpers.strip_tags(legal["gstin"]).strip.upcase
      end
      if legal["customer_support_email"].is_a?(String)
        legal["customer_support_email"] = legal["customer_support_email"].downcase
      end
      if legal["grievance_officer"].is_a?(Hash)
        gov = legal["grievance_officer"]
        %w[name designation email phone address].each do |field|
          if gov[field].is_a?(String)
            gov[field] = ActionController::Base.helpers.strip_tags(gov[field]).strip
          end
        end
        if gov["email"].is_a?(String)
          gov["email"] = gov["email"].downcase
        end
      end
    end
  end

  def validate_storefront_config
    return if storefront_config.blank?

    unless storefront_config.is_a?(Hash)
      errors.add(:storefront_config, "must be a JSON object")
      return
    end

    # Theme allowlist
    if storefront_config["theme"].present? && ALLOWED_THEMES.exclude?(storefront_config["theme"].to_s)
      errors.add(:storefront_config, "theme must be one of: #{ALLOWED_THEMES.join(', ')}")
    end

    # Colors validation
    if (colors = storefront_config["colors"]).present?
      unless colors.is_a?(Hash)
        errors.add(:storefront_config, "colors must be an object")
      else
        %w[primary accent secondary neutral].each do |color_key|
          val = colors[color_key]
          next if val.blank?

          unless val.is_a?(String) && val.match?(HEX_COLOR_REGEX)
            errors.add(:storefront_config, "colors.#{color_key} must be a valid hex color code (e.g. #7c3aed)")
          end
        end
      end
    end

    # Typography validation
    if (typo = storefront_config["typography"]).present?
      unless typo.is_a?(Hash)
        errors.add(:storefront_config, "typography must be an object")
      else
        if typo["font_family"].present? && ALLOWED_FONTS.exclude?(typo["font_family"].to_s)
          errors.add(:storefront_config, "typography.font_family must be one of: #{ALLOWED_FONTS.join(', ')}")
        end
        if typo["heading_font"].present? && ALLOWED_HEADING_FONTS.exclude?(typo["heading_font"].to_s)
          errors.add(:storefront_config, "typography.heading_font must be one of: #{ALLOWED_HEADING_FONTS.join(', ')}")
        end
      end
    end

    # Layout validation
    if (layout = storefront_config["layout"]).present?
      if layout.is_a?(Hash)
        if layout["banner_style"].present? && ALLOWED_BANNER_STYLES.exclude?(layout["banner_style"].to_s)
          errors.add(:storefront_config, "layout.banner_style must be one of: #{ALLOWED_BANNER_STYLES.join(', ')}")
        end
        if layout["product_grid_columns"].present? && ALLOWED_GRID_COLUMNS.exclude?(layout["product_grid_columns"].to_i)
          errors.add(:storefront_config, "layout.product_grid_columns must be 3 or 4")
        end
      end
    end

    # Asset URLs validation
    %w[logo_url favicon_url].each do |url_key|
      url_val = storefront_config[url_key]
      next if url_val.blank?

      unless url_val.is_a?(String) && url_val.match?(SAFE_URL_REGEX) && !url_val.match?(/javascript:|data:/i)
        errors.add(:storefront_config, "#{url_key} must be a safe URL or asset path")
      end
    end

    # Social links validation
    if (social = storefront_config["social_links"]).present?
      if social.is_a?(Hash)
        social.each do |platform, url_val|
          next if url_val.blank?

          unless url_val.is_a?(String) && url_val.match?(/\Ahttps?:\/\/[^\s"'>]+\z/i)
            errors.add(:storefront_config, "social_links.#{platform} must be a valid https URL")
          end
        end
      end
    end

    # Navigation links validation
    if (nav = storefront_config["navigation"]).present?
      if nav.is_a?(Array)
        nav.each_with_index do |item, idx|
          unless item.is_a?(Hash) && item["label"].present? && item["path"].is_a?(String) && item["path"].match?(SAFE_PATH_REGEX)
            errors.add(:storefront_config, "navigation[#{idx}] must contain a label and a relative path starting with /")
          end
        end
      end
    end

    # Legal configuration validation
    if (legal = storefront_config["legal"]).present?
      unless legal.is_a?(Hash)
        errors.add(:storefront_config, "legal must be an object")
      else
        if legal["entity_structure"].present? && ALLOWED_ENTITY_STRUCTURES.exclude?(legal["entity_structure"].to_s)
          errors.add(:storefront_config, "legal.entity_structure must be one of: #{ALLOWED_ENTITY_STRUCTURES.join(', ')}")
        end

        structure = legal["entity_structure"].to_s
        reg_num = legal["registration_number"].to_s.strip
        if reg_num.present?
          case structure
          when "private_limited_company", "public_limited_company"
            unless reg_num.match?(CIN_REGEX)
              errors.add(:storefront_config, "legal.registration_number (CIN) must be a valid 21-character Corporate Identification Number (e.g. U74999MH2023PTC123456)")
            end
          when "limited_liability_partnership"
            unless reg_num.match?(LLPIN_REGEX)
              errors.add(:storefront_config, "legal.registration_number (LLPIN) must be a valid LLP Identification Number (e.g. AAA-1234)")
            end
          end
        end

        gstin = legal["gstin"].to_s.strip
        if gstin.present? && !gstin.match?(GSTIN_REGEX)
          errors.add(:storefront_config, "legal.gstin must be a valid 15-character GSTIN (e.g. 27AAPFU0955K1ZV)")
        elsif GstCalculator.demo_gstin?(gstin) && !GstCalculator.demo_gstin_allowed?
          errors.add(:storefront_config, "legal.gstin is the example GSTIN; enter the store's own GST registration number")
        end

        if legal["customer_support_email"].present? && !legal["customer_support_email"].to_s.match?(URI::MailTo::EMAIL_REGEXP)
          errors.add(:storefront_config, "legal.customer_support_email must be a valid email address")
        end

        if (gov = legal["grievance_officer"]).present?
          if gov.is_a?(Hash)
            if gov["email"].present? && !gov["email"].to_s.match?(URI::MailTo::EMAIL_REGEXP)
              errors.add(:storefront_config, "legal.grievance_officer.email must be a valid email address")
            end
          else
            errors.add(:storefront_config, "legal.grievance_officer must be an object")
          end
        end
      end
    end
  end

  def validate_business_settings
    return if business_settings.blank?

    unless business_settings.is_a?(Hash)
      errors.add(:business_settings, "must be a JSON object")
      return
    end

    if business_settings.key?("shipping_flat_rate")
      unless Inr.valid_amount?(business_settings["shipping_flat_rate"])
        errors.add(:business_settings, "shipping_flat_rate must be a non-negative amount with at most two decimals")
      end
    end

    if business_settings.key?("free_shipping_threshold")
      unless Inr.valid_amount?(business_settings["free_shipping_threshold"])
        errors.add(:business_settings, "free_shipping_threshold must be a non-negative amount with at most two decimals")
      end
    end

    if business_settings.key?("tax_rate")
      rate = BigDecimal(business_settings["tax_rate"].to_s, exception: false)
      if rate.nil? || rate.negative? || rate > 1
        errors.add(:business_settings, "tax_rate must be between 0.0 and 1.0")
      end
    end

    if business_settings.key?("tax_rate") && !business_settings["tax_rate"].nil? && !GstCalculator.allowed_rate?(business_settings["tax_rate"])
      errors.add(:business_settings, "tax_rate must be an official GST rate (0, 0.0025, 0.015, 0.03, 0.05, 0.18 or 0.40)")
    end

    if business_settings["shipping_tax_method"].present? && GstCalculator::SHIPPING_TAX_METHODS.exclude?(business_settings["shipping_tax_method"].to_s)
      errors.add(:business_settings, "shipping_tax_method must be one of #{GstCalculator::SHIPPING_TAX_METHODS.join(', ')}")
    end

    if business_settings["gst_state"].present?
      configured_state = GstCalculator.normalize_state(business_settings["gst_state"])
      gstin_state = GstCalculator.gstin_state(self)
      if configured_state.nil?
        errors.add(:business_settings, "gst_state must be a valid Indian state or union territory")
      elsif gstin_state && !gstin_state.casecmp?(configured_state)
        errors.add(:business_settings, "gst_state (#{configured_state}) does not match the state of the GSTIN (#{gstin_state})")
      end
    end

    %w[invoice_prefix credit_note_prefix].each do |key|
      if business_settings[key].present? && !business_settings[key].to_s.match?(/\A[A-Za-z0-9]{1,4}\z/)
        errors.add(:business_settings, "#{key} must be 1 to 4 letters or digits")
      end
    end
    if InvoiceSequence.prefix_for(self, "invoice") == InvoiceSequence.prefix_for(self, "credit_note")
      errors.add(:business_settings, "credit_note_prefix must differ from invoice_prefix")
    end

    # GST requires one consistent series per financial year: once a document has been numbered
    # this financial year, its prefix can only change from the next one (1 April).
    if persisted? && will_save_change_to_business_settings?
      previous = Organization.new(business_settings: business_settings_in_database)
      fiscal_year = InvoiceSequence.fiscal_year_for(Time.current)
      InvoiceSequence::DOCUMENT_TYPES.each do |document_type, config|
        next if InvoiceSequence.prefix_for(previous, document_type) == InvoiceSequence.prefix_for(self, document_type)
        next unless InvoiceSequence.where(org_id: id, document_type: document_type, fiscal_year: fiscal_year).where("last_number > 0").exists?

        errors.add(:business_settings, "#{config[:setting]} can't change during financial year #{fiscal_year} because documents have already been issued in this series; it can be changed from 1 April")
      end
    end

    if business_settings["cod_max_order_value"].present?
      limit = BigDecimal(business_settings["cod_max_order_value"].to_s, exception: false)
      unless Inr.valid_amount?(business_settings["cod_max_order_value"]) && limit.positive?
        errors.add(:business_settings, "cod_max_order_value must be a positive amount with at most two decimals, or blank for no limit")
      end
    end

    if business_settings.key?("return_window_days")
      days = Integer(business_settings["return_window_days"].to_s, 10, exception: false)
      if days.nil? || days.negative? || days > 90
        errors.add(:business_settings, "return_window_days must be a whole number between 0 and 90")
      end
    end

    %w[standard_delivery_days remote_delivery_days].each do |key|
      value = business_settings[key]
      if value.present? && (!value.is_a?(String) || value.strip.length > 40)
        errors.add(:business_settings, "#{key} must be short text such as \"3-5 business days\" (at most 40 characters)")
      end
    end

    if business_settings.key?("unserviceable_pincodes")
      pins = business_settings["unserviceable_pincodes"]
      if !pins.is_a?(Array)
        errors.add(:business_settings, "unserviceable_pincodes must be a list of PIN codes")
      elsif pins.size > MAX_UNSERVICEABLE_PINCODES
        errors.add(:business_settings, "unserviceable_pincodes can have at most #{MAX_UNSERVICEABLE_PINCODES} entries")
      elsif (invalid = pins.reject { |pin| pin.is_a?(String) && pin.strip.match?(/\A[1-9]\d{2,5}\z/) }).any?
        errors.add(:business_settings, "unserviceable_pincodes has invalid entries (use 3 to 6 digits, not starting with 0): #{invalid.first(5).map(&:to_s).join(', ')}")
      end
    end

    if business_settings.key?("order_notification_emails")
      emails = business_settings["order_notification_emails"]
      if !emails.is_a?(Array)
        errors.add(:business_settings, "order_notification_emails must be a list of email addresses")
      elsif emails.size > MAX_ORDER_NOTIFICATION_EMAILS
        errors.add(:business_settings, "order_notification_emails can have at most #{MAX_ORDER_NOTIFICATION_EMAILS} addresses")
      elsif (invalid = emails.reject { |e| e.is_a?(String) && e.strip.match?(URI::MailTo::EMAIL_REGEXP) }).any?
        errors.add(:business_settings, "order_notification_emails has invalid addresses: #{invalid.map(&:to_s).join(', ')}")
      end
    end
  end

  def deep_dup(hash)
    Marshal.load(Marshal.dump(hash))
  end

  def deep_merge(target, source)
    target = target.dup
    source.each_pair do |key, val|
      target_val = target[key]
      if target_val.is_a?(Hash) && val.is_a?(Hash)
        target[key] = deep_merge(target_val, val)
      elsif !val.nil?
        target[key] = val
      end
    end
    target
  end
end
