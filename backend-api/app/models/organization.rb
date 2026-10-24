# app/models/organization.rb
# frozen_string_literal: true

class Organization < ApplicationRecord
  has_many :orders, foreign_key: :org_id, dependent: :restrict_with_error
  has_many :users, foreign_key: :org_id, dependent: :destroy
  has_many :categories, foreign_key: :org_id, dependent: :destroy  
  has_many :products, foreign_key: :org_id, dependent: :destroy
  has_many :coupons, foreign_key: :org_id, dependent: :destroy
  has_many :reviews, foreign_key: :org_id, dependent: :destroy
  has_many :addresses, foreign_key: :org_id, dependent: :destroy
  has_many :merchant_payment_configs, foreign_key: :org_id, dependent: :destroy
  has_many :payment_configs, foreign_key: :org_id, class_name: "MerchantPaymentConfig", dependent: :destroy
  has_one :active_payment_config, -> { where(is_active: true, provider: "razorpay") }, class_name: "MerchantPaymentConfig", foreign_key: :org_id

  def self.current_store
    slug = ENV["STORE_SLUG"].presence
    org = (slug ? find_by(slug: slug) : nil) || find_by(slug: "carty") || first
    org ||= create!(
      name: ENV.fetch("STORE_NAME", "Carty"),
      slug: slug.presence || "carty",
      is_active: true,
      status: "published"
    )
    org
  end

  def self.current_store=(store)
    @current_store = store
  end

  HEX_COLOR_REGEX = /\A#(?:[0-9a-fA-F]{3}){1,2}\z/
  SAFE_URL_REGEX = /\A(?:https?:\/\/|\/)[^\s"'>]+\z/i
  SAFE_PATH_REGEX = /\A\/[^\s"'>]*\z/

  ALLOWED_THEMES = %w[modern classic minimal vibrant].freeze
  ALLOWED_FONTS = %w[Inter Outfit Roboto Poppins Playfair\ Display].freeze
  ALLOWED_HEADING_FONTS = %w[Outfit Inter Playfair\ Display Poppins Roboto].freeze
  ALLOWED_BANNER_STYLES = %w[standard hero_split minimal].freeze
  ALLOWED_GRID_COLUMNS = [3, 4].freeze

  DEFAULT_STOREFRONT_CONFIG = {
    "store_name" => nil,
    "tagline" => "Modern Fashion and Lifestyle",
    "description" => "Your trusted e-commerce destination for quality products at great prices.",
    "logo_url" => "/logo.svg",
    "favicon_url" => "/favicon.ico",
    "theme" => "modern",
    "colors" => {
      "primary" => "#7c3aed",
      "accent" => "#ec4899",
      "secondary" => "#14b8a6",
      "neutral" => "#171717"
    },
    "typography" => {
      "font_family" => "Inter",
      "heading_font" => "Outfit"
    },
    "layout" => {
      "banner_style" => "standard",
      "product_grid_columns" => 4,
      "show_featured_products" => true,
      "show_new_arrivals" => true,
      "show_categories" => true,
      "show_promotions" => true,
      "show_newsletter" => true
    },
    "contact" => {
      "email" => nil,
      "phone" => nil,
      "address" => nil
    },
    "social_links" => {
      "facebook" => nil,
      "twitter" => nil,
      "instagram" => nil,
      "linkedin" => nil
    },
    "navigation" => [
      { "label" => "Home", "path" => "/" },
      { "label" => "Products", "path" => "/products" }
    ],
    "footer" => {
      "about_text" => "Your trusted e-commerce destination for quality products at great prices.",
      "copyright_text" => nil,
      "quick_links" => [
        { "label" => "Home", "path" => "/" },
        { "label" => "Products", "path" => "/products" },
        { "label" => "Shopping Cart", "path" => "/cart" }
      ],
      "customer_service_links" => [
        { "label" => "Contact Us", "path" => "/contact" },
        { "label" => "Shipping Info", "path" => "/shipping" },
        { "label" => "Returns", "path" => "/returns" }
      ]
    }
  }.freeze

  DEFAULT_BUSINESS_SETTINGS = {
    "shipping_flat_rate" => 50.00,
    "free_shipping_threshold" => 999.00,
    "remote_surcharge" => 100.00,
    "tax_rate" => 0.18,
    "tax_name" => "GST (18%)",
    "return_window_days" => 14
  }.freeze

  STATUSES = %w[draft published archived].freeze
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
  validate :slug_not_reserved
  validate :validate_storefront_config
  validate :validate_business_settings

  def draft?
    status == "draft"
  end

  def published?
    status == "published"
  end

  def archived?
    status == "archived"
  end

  def publish!
    update!(status: "published")
  end

  def unpublish!
    update!(status: "draft")
  end

  def effective_storefront_config
    base = deep_dup(DEFAULT_STOREFRONT_CONFIG)
    overrides = storefront_config.is_a?(Hash) ? storefront_config : {}
    merged = deep_merge(base, overrides)

    merged["store_name"] = name if merged["store_name"].blank?
    if merged.dig("footer", "copyright_text").blank?
      merged["footer"] ||= {}
      merged["footer"]["copyright_text"] = "© #{Time.current.year} #{name}. All rights reserved."
    end

    merged
  end

  def effective_business_settings
    base = deep_dup(DEFAULT_BUSINESS_SETTINGS)
    overrides = business_settings.is_a?(Hash) ? business_settings : {}
    deep_merge(base, overrides)
  end

  def public_storefront_config
    eff_store = effective_storefront_config
    eff_biz = effective_business_settings

    {
      store_name: eff_store["store_name"] || name,
      slug: slug,
      status: status,
      ai_enabled: (defined?(::Ai) && ::Ai.respond_to?(:enabled?) ? ::Ai.enabled? : false),
      tagline: eff_store["tagline"],
      description: eff_store["description"],
      logo_url: eff_store["logo_url"],
      favicon_url: eff_store["favicon_url"],
      theme: eff_store["theme"],
      colors: eff_store["colors"],
      typography: eff_store["typography"],
      layout: eff_store["layout"],
      contact: eff_store["contact"],
      social_links: eff_store["social_links"],
      navigation: eff_store["navigation"],
      policies: {
        free_shipping_threshold: eff_biz["free_shipping_threshold"].to_f,
        shipping_flat_rate: eff_biz["shipping_flat_rate"].to_f,
        tax_rate: eff_biz["tax_rate"].to_f,
        tax_name: eff_biz["tax_name"].to_s,
        return_window_days: eff_biz["return_window_days"].to_i
      }
    }
  end

  private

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
  end

  def validate_storefront_config
    return if storefront_config.blank?

    unless storefront_config.is_a?(Hash)
      errors.add(:storefront_config, "must be a JSON object")
      return
    end

    # Theme allowlist
    if storefront_config["theme"].present? && !ALLOWED_THEMES.include?(storefront_config["theme"].to_s)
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
        if typo["font_family"].present? && !ALLOWED_FONTS.include?(typo["font_family"].to_s)
          errors.add(:storefront_config, "typography.font_family must be one of: #{ALLOWED_FONTS.join(', ')}")
        end
        if typo["heading_font"].present? && !ALLOWED_HEADING_FONTS.include?(typo["heading_font"].to_s)
          errors.add(:storefront_config, "typography.heading_font must be one of: #{ALLOWED_HEADING_FONTS.join(', ')}")
        end
      end
    end

    # Layout validation
    if (layout = storefront_config["layout"]).present?
      if layout.is_a?(Hash)
        if layout["banner_style"].present? && !ALLOWED_BANNER_STYLES.include?(layout["banner_style"].to_s)
          errors.add(:storefront_config, "layout.banner_style must be one of: #{ALLOWED_BANNER_STYLES.join(', ')}")
        end
        if layout["product_grid_columns"].present? && !ALLOWED_GRID_COLUMNS.include?(layout["product_grid_columns"].to_i)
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
  end

  def validate_business_settings
    return if business_settings.blank?

    unless business_settings.is_a?(Hash)
      errors.add(:business_settings, "must be a JSON object")
      return
    end

    if business_settings.key?("shipping_flat_rate")
      val = business_settings["shipping_flat_rate"]
      if val.nil? || val.to_f < 0
        errors.add(:business_settings, "shipping_flat_rate must be non-negative")
      end
    end

    if business_settings.key?("free_shipping_threshold")
      val = business_settings["free_shipping_threshold"]
      if val.nil? || val.to_f < 0
        errors.add(:business_settings, "free_shipping_threshold must be non-negative")
      end
    end

    if business_settings.key?("tax_rate")
      val = business_settings["tax_rate"]
      if val.nil? || val.to_f < 0.0 || val.to_f > 1.0
        errors.add(:business_settings, "tax_rate must be between 0.0 and 1.0")
      end
    end

    if business_settings.key?("return_window_days")
      val = business_settings["return_window_days"]
      if val.nil? || !val.to_i.to_s == val.to_s || val.to_i < 0 || val.to_i > 90
        errors.add(:business_settings, "return_window_days must be an integer between 0 and 90")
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
