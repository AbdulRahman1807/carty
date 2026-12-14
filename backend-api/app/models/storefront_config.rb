# frozen_string_literal: true

# A store's storefront configuration: the JSON document in organizations.storefront_config that
# holds its name, look, contact details, legal disclosures, links and footer.
#
# The owner saves only what they changed. This class lays that over the defaults (#effective),
# fills the gaps between the public contact details and the legal customer-care details, and
# answers questions about what was saved (the support email, which legal disclosures are still
# missing). .sanitize! cleans a document before it is saved; StorefrontConfigValidator checks it.
class StorefrontConfig
  DEFAULTS = {
    "store_name" => nil,
    "tagline" => "",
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
    # What shoppers are asked and offered, in the store's own words. Plain text only.
    "wording" => {
      "return_reasons" => ["Damaged or defective", "Wrong item received", "Not what I expected", "Not as described", "Changed my mind", "Other"],
      "review_prompt" => "How is the quality and value?",
      "chat_placeholder" => "Ask about products, prices, delivery...",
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
        { "label" => "Shipping Info", "path" => "/shipping-policy" },
        { "label" => "Returns", "path" => "/refund-policy" },
      ],
    },
  }.freeze

  # Applies the owner's changes to the saved document as a JSON Merge Patch (RFC 7396): a key set
  # to null is removed, so its default applies again; objects are merged; anything else replaces.
  def self.merge_patch(saved, changes)
    changes.each_with_object(saved.deep_dup) do |(key, value), merged|
      if value.nil?
        merged.delete(key)
      elsif value.is_a?(Hash)
        merged[key] = merge_patch(merged[key].is_a?(Hash) ? merged[key] : {}, value)
      else
        merged[key] = value
      end
    end
  end

  # Cleans a saved document in place: HTML removed from text, surrounding spaces trimmed, colours
  # lower-cased, registration numbers and GSTINs upper-cased, legal emails lower-cased. Values
  # that are not strings and sections that are not objects are left for the validator to report.
  def self.sanitize!(config)
    return unless config.is_a?(Hash)

    clean(config, text: %w[store_name tagline description])
    config["colors"].each { |key, color| config["colors"][key] = color.strip.downcase if color.is_a?(String) } if config["colors"].is_a?(Hash)
    clean(config["contact"], text: %w[email phone address])
    clean_wording(config["wording"])

    legal = config["legal"]
    clean(legal, text: %w[legal_entity_name registered_address customer_support_phone],
                 upcase: %w[registration_number gstin],
                 downcase: %w[customer_support_email])
    clean(legal["grievance_officer"], text: %w[name designation phone address], downcase: %w[email]) if legal.is_a?(Hash)
  end

  # text fields: HTML removed and trimmed. upcase/downcase fields: the same, then the case changed.
  def self.clean(section, text: [], upcase: [], downcase: [])
    return unless section.is_a?(Hash)

    text.each { |field| section[field] = plain_text(section[field]) if section[field].is_a?(String) }
    upcase.each { |field| section[field] = plain_text(section[field]).upcase if section[field].is_a?(String) }
    downcase.each { |field| section[field] = plain_text(section[field]).downcase if section[field].is_a?(String) }
  end
  private_class_method :clean

  # strip_tags writes &, <, apostrophes and non-breaking spaces as entities, and these values are
  # kept and shown as text, so they are read back as text. Repeated until nothing changes, so that
  # markup typed as entities is removed too instead of coming back as markup.
  def self.plain_text(value)
    loop do
      text = Nokogiri::HTML5.fragment(ActionController::Base.helpers.strip_tags(value)).text.strip
      return text if text == value

      value = text
    end
  end
  private_class_method :plain_text

  def self.clean_wording(wording)
    clean(wording, text: %w[review_prompt chat_placeholder])
    return unless wording.is_a?(Hash) && wording["return_reasons"].is_a?(Array)

    wording["return_reasons"] = wording["return_reasons"].map { |reason| reason.is_a?(String) ? plain_text(reason) : reason }
  end
  private_class_method :clean_wording

  # saved: the organization's storefront_config column. organization_name: the store's own
  # name, used where the document leaves the display name blank and for the copyright line.
  def initialize(saved, organization_name:)
    @saved = saved.is_a?(Hash) ? saved : {}
    @organization_name = organization_name
  end

  # The document as the storefront uses it: defaults, then what was saved, then the fallbacks
  # between the contact and legal sections. A new copy on every call.
  def effective
    merged = ConfigOverlay.apply(DEFAULTS, @saved)

    merged["store_name"] = @organization_name if merged["store_name"].blank?
    fill_copyright(merged)
    if merged["legal"].is_a?(Hash)
      fill_legal_from_contact(merged)
      fill_contact_from_legal(merged)
    end
    merged
  end

  # Where customers should write to: the legal customer-support email, else the public
  # contact email. nil when the store hasn't set either.
  def support_email
    config = effective
    (object(config["legal"])["customer_support_email"].presence || object(config["contact"])["email"].presence)&.strip
  end

  # The legal details a store must give before it can open, as the keys the owner sees: legal
  # name, address, a way to reach support, a grievance officer, and a registration number for
  # companies (cin) and LLPs (llpin). Empty when everything is there.
  def missing_legal_disclosures
    config = effective
    legal = object(config["legal"])
    contact = object(config["contact"])
    officer = object(legal["grievance_officer"])
    saved_legal = object(@saved["legal"])

    missing = []
    missing << "legal_entity_name" if saved_legal["legal_entity_name"].blank? && legal["legal_entity_name"].blank?
    missing << "registered_address" if (legal["registered_address"].presence || contact["address"].presence).blank?

    has_support = legal["customer_support_email"].present? || contact["email"].present? ||
                  legal["customer_support_phone"].present? || contact["phone"].present?
    missing << "customer_support_contact" unless has_support

    missing << "grievance_officer_name" if officer["name"].blank?
    missing << "grievance_officer_email" if officer["email"].blank? && legal["customer_support_email"].blank? && contact["email"].blank?

    case legal["entity_structure"].to_s
    when "private_limited_company", "public_limited_company"
      missing << "cin" if legal["registration_number"].blank?
    when "limited_liability_partnership"
      missing << "llpin" if legal["registration_number"].blank?
    end

    missing
  end

  private

  def object(value)
    value.is_a?(Hash) ? value : {}
  end

  def fill_copyright(merged)
    return if merged.dig("footer", "copyright_text").present?

    merged["footer"] ||= {}
    merged["footer"]["copyright_text"] = "© #{Time.current.year} #{@organization_name}. All rights reserved."
  end

  # A legal detail left blank takes the public contact detail, and the grievance officer, if
  # they have none of their own, take the legal customer-care details.
  def fill_legal_from_contact(merged)
    legal = merged["legal"]
    legal["legal_entity_name"] = merged["store_name"] if legal["legal_entity_name"].blank?
    legal["registered_address"] = merged.dig("contact", "address") if legal["registered_address"].blank?
    legal["customer_support_email"] = merged.dig("contact", "email") if legal["customer_support_email"].blank?
    legal["customer_support_phone"] = merged.dig("contact", "phone") if legal["customer_support_phone"].blank?
    return unless legal["grievance_officer"].is_a?(Hash)

    officer = legal["grievance_officer"]
    officer["email"] = legal["customer_support_email"] if officer["email"].blank?
    officer["address"] = legal["registered_address"] if officer["address"].blank?
    officer["phone"] = legal["customer_support_phone"] if officer["phone"].blank?
  end

  # One set of contact details: a public contact detail left blank takes the legal one, so a
  # store that only filled in the legal customer-care fields still shows them in its footer.
  def fill_contact_from_legal(merged)
    legal = merged["legal"]
    merged["contact"] = {} unless merged["contact"].is_a?(Hash)
    contact = merged["contact"]
    contact["email"] = legal["customer_support_email"] if contact["email"].blank?
    contact["phone"] = legal["customer_support_phone"] if contact["phone"].blank?
    contact["address"] = legal["registered_address"] if contact["address"].blank?
  end
end
