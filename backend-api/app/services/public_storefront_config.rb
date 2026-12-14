# frozen_string_literal: true

# What the public may know about a store, for GET /api/v1/storefront/config: who the store is,
# how it looks, how to reach it, its legal details and the policies shoppers need (shipping,
# tax, returns, cash on delivery). Nothing else from the store's settings is included.
#
# A store that is still a draft shows the public only #coming_soon: its name and look.
class PublicStorefrontConfig
  def initialize(store)
    @store = store
  end

  def as_json(*)
    config = @store.effective_storefront_config

    {
      store_name: config["store_name"] || @store.name,
      slug: @store.slug,
      # The storefront's public address, for canonical links and share previews.
      site_url: site_url,
      status: @store.status,
      ai_enabled: Ai.enabled?,
      tagline: config["tagline"],
      description: config["description"],
      **branding(config),
      theme: config["theme"],
      colors: config["colors"],
      typography: config["typography"],
      layout: config["layout"],
      contact: config["contact"],
      wording: config["wording"],
      social_links: config["social_links"],
      navigation: config["navigation"],
      legal: config["legal"],
      legal_disclosures_configured: @store.legal_disclosures_configured?,
      missing_legal_disclosures: @store.missing_legal_disclosures,
      # Which of the store's own pages (About, FAQ) have something to show, for links and the sitemap.
      pages: StorePage.published_for(@store.id),
      announcement: (current = Announcement.current(@store.id)) && AnnouncementBlueprint.render_as_hash(current),
      policies: policies,
    }
  end

  # What a draft store shows on its "coming soon" page: who the store is and how it looks,
  # nothing about its catalogue, policies or settings.
  def coming_soon
    config = @store.effective_storefront_config

    {
      store_name: config["store_name"] || @store.name,
      site_url: site_url,
      status: @store.status,
      tagline: config["tagline"],
      **branding(config),
      theme: config["theme"],
      colors: config["colors"],
      typography: config["typography"],
    }
  end

  private

  def site_url
    Rails.configuration.client_url.to_s.chomp("/")
  end

  # The uploaded logo and favicon where there are any, else the configured addresses.
  def branding(config)
    logo = @store.logo_image
    icons = @store.favicon_urls
    {
      logo_url: logo ? logo[:url] : config["logo_url"],
      logo: logo,
      favicon_url: icons ? icons[:icon] : config["favicon_url"],
      apple_touch_icon_url: icons&.dig(:apple_touch_icon),
    }
  end

  def policies
    settings = @store.effective_business_settings
    delivery_times = ShippingCalculator.delivery_times(@store)
    {
      # nil when free shipping is off (0), as ShippingCalculator charges it.
      free_shipping_threshold: decimal(settings["free_shipping_threshold"]).then { |threshold| threshold if threshold.positive? },
      shipping_flat_rate: decimal(settings["shipping_flat_rate"]),
      remote_surcharge: ShippingCalculator.rates_for(@store)[:remote_surcharge],
      standard_delivery_days: delivery_times[:standard],
      remote_delivery_days: delivery_times[:remote],
      tax_rate: decimal(settings["tax_rate"]),
      prices_include_tax: settings["prices_include_tax"].nil? ? true : ActiveModel::Type::Boolean.new.cast(settings["prices_include_tax"]),
      return_window_days: settings["return_window_days"].to_i,
      cash_on_delivery: CashOnDelivery.enabled?(@store),
      cod_max_order_value: (decimal(settings["cod_max_order_value"]) if settings["cod_max_order_value"].present?),
    }
  end

  # An amount or rate setting as BigDecimal; unset or unreadable is zero.
  def decimal(value)
    BigDecimal(value.to_s, exception: false) || BigDecimal("0")
  end
end
