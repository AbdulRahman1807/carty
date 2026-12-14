# frozen_string_literal: true

# Checks a store's storefront configuration (organizations.storefront_config) before it is saved:
# the theme, colours and fonts must be ones the storefront knows, links must be safe, and the
# legal details must have the shape Indian law expects (CIN, LLPIN, GSTIN). Every problem found
# is reported, section by section.
#
#   validates_with StorefrontConfigValidator
#
# A value of the wrong type is an error where the storefront could not use it (colors, typography,
# contact, legal, grievance_officer, footer, and any text field given a number or object) and is
# ignored where it simply would not be shown (layout, social_links, navigation). Values are checked
# as StorefrontConfig.sanitize! left them.
class StorefrontConfigValidator < ActiveModel::Validator
  HEX_COLOR_REGEX = /\A#(?:[0-9a-fA-F]{3}){1,2}\z/
  # A path on this store starts with one slash: browsers read "//host" and "/\host" as another site.
  SAFE_URL_REGEX = %r{\A(?:https?://|/(?![/\\]))[^\s"'<>\\]+\z}i
  SAFE_PATH_REGEX = %r{\A/(?![/\\])[^\s"'<>\\]*\z}
  SOCIAL_URL_REGEX = %r{\Ahttps?://[^\s"'>]+\z}i

  CIN_REGEX = /\A[L|U][0-9]{5}[A-Z]{2}[0-9]{4}[A-Z]{3}[0-9]{6}\z/
  LLPIN_REGEX = /\A(?:[A-Z]{3}-[0-9]{4}|[A-Z0-9]{7,8})\z/
  GSTIN_REGEX = /\A[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}\z/

  ALLOWED_THEMES = %w[modern classic minimal vibrant].freeze
  ALLOWED_FONTS = ["Inter", "Outfit", "Roboto", "Poppins", "Playfair Display"].freeze
  ALLOWED_HEADING_FONTS = ["Outfit", "Inter", "Playfair Display", "Poppins", "Roboto"].freeze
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
  MAX_RETURN_REASONS = 10
  MAX_RETURN_REASON_LENGTH = 60
  WORDING_TEXT_LIMITS = { "review_prompt" => 150, "chat_placeholder" => 80 }.freeze
  COLOR_KEYS = %w[primary accent secondary neutral].freeze
  ASSET_URL_KEYS = %w[logo_url favicon_url].freeze

  # Fields that hold plain text. Emails are not listed: they have their own, stricter check.
  TEXT_FIELDS = %w[store_name tagline description].freeze
  CONTACT_TEXT_FIELDS = %w[phone address].freeze
  LEGAL_TEXT_FIELDS = %w[legal_entity_name registered_address customer_support_phone].freeze
  OFFICER_TEXT_FIELDS = %w[name designation phone address].freeze

  def validate(record)
    config = record.storefront_config
    return if config.blank?

    problems = config.is_a?(Hash) ? problems_in(config) : ["must be a JSON object"]
    problems.each { |problem| record.errors.add(:storefront_config, problem) }
  end

  private

  def problems_in(config)
    [
      text_problems(nil, config, TEXT_FIELDS),
      theme_problems(config["theme"]),
      color_problems(config["colors"]),
      typography_problems(config["typography"]),
      layout_problems(config["layout"]),
      asset_url_problems(config),
      social_link_problems(config["social_links"]),
      link_list_problems("navigation", config["navigation"]),
      footer_problems(config["footer"]),
      contact_problems(config["contact"]),
      legal_problems(config["legal"]),
      wording_problems(config["wording"]),
    ].flatten
  end

  # Each of the fields that is present must be a string. path: the section's name, nil at the top.
  def text_problems(path, section, fields)
    fields.filter_map do |field|
      value = section[field]
      next if value.nil? || value.is_a?(String)

      "#{[path, field].compact.join('.')} must be text"
    end
  end

  def theme_problems(theme)
    return [] if theme.blank? || ALLOWED_THEMES.include?(theme.to_s)

    ["theme must be one of: #{ALLOWED_THEMES.join(', ')}"]
  end

  def color_problems(colors)
    return [] if colors.blank?
    return ["colors must be an object"] unless colors.is_a?(Hash)

    COLOR_KEYS.filter_map do |key|
      value = colors[key]
      next if value.blank? || (value.is_a?(String) && value.match?(HEX_COLOR_REGEX))

      "colors.#{key} must be a valid hex color code (e.g. #7c3aed)"
    end
  end

  def typography_problems(typography)
    return [] if typography.blank?
    return ["typography must be an object"] unless typography.is_a?(Hash)

    problems = []
    if typography["font_family"].present? && ALLOWED_FONTS.exclude?(typography["font_family"].to_s)
      problems << "typography.font_family must be one of: #{ALLOWED_FONTS.join(', ')}"
    end
    if typography["heading_font"].present? && ALLOWED_HEADING_FONTS.exclude?(typography["heading_font"].to_s)
      problems << "typography.heading_font must be one of: #{ALLOWED_HEADING_FONTS.join(', ')}"
    end
    problems
  end

  def layout_problems(layout)
    return [] unless layout.present? && layout.is_a?(Hash)

    problems = []
    if layout["banner_style"].present? && ALLOWED_BANNER_STYLES.exclude?(layout["banner_style"].to_s)
      problems << "layout.banner_style must be one of: #{ALLOWED_BANNER_STYLES.join(', ')}"
    end
    if layout["product_grid_columns"].present? && ALLOWED_GRID_COLUMNS.exclude?(layout["product_grid_columns"].to_i)
      problems << "layout.product_grid_columns must be 3 or 4"
    end
    problems
  end

  def asset_url_problems(config)
    ASSET_URL_KEYS.filter_map do |key|
      url = config[key]
      next if url.blank?
      next if url.is_a?(String) && url.match?(SAFE_URL_REGEX) && !url.match?(/javascript:|data:/i)

      "#{key} must be a safe URL or asset path"
    end
  end

  def social_link_problems(social_links)
    return [] unless social_links.present? && social_links.is_a?(Hash)

    social_links.filter_map do |platform, url|
      next if url.blank? || (url.is_a?(String) && url.match?(SOCIAL_URL_REGEX))

      "social_links.#{platform} must be a valid https URL"
    end
  end

  def link_list_problems(path, links)
    return [] unless links.present? && links.is_a?(Array)

    links.each_with_index.filter_map do |item, index|
      next if item.is_a?(Hash) && item["label"].present? && item["path"].is_a?(String) && item["path"].match?(SAFE_PATH_REGEX)

      "#{path}[#{index}] must contain a label and a relative path starting with /"
    end
  end

  def footer_problems(footer)
    return [] if footer.blank?
    return ["footer must be an object"] unless footer.is_a?(Hash)

    [
      text_problems("footer", footer, %w[about_text copyright_text]),
      link_list_problems("footer.quick_links", footer["quick_links"]),
      link_list_problems("footer.customer_service_links", footer["customer_service_links"]),
    ].flatten
  end

  def contact_problems(contact)
    return [] if contact.blank?
    return ["contact must be an object"] unless contact.is_a?(Hash)

    [email_problems("contact.email", contact["email"]), text_problems("contact", contact, CONTACT_TEXT_FIELDS)].flatten
  end

  def wording_problems(wording)
    return [] if wording.nil?
    return ["wording must be an object"] unless wording.is_a?(Hash)

    [return_reason_problems(wording["return_reasons"]), wording_text_problems(wording)].flatten
  end

  def return_reason_problems(reasons)
    return [] if reasons.nil?

    listed = reasons.is_a?(Array) && reasons.size.between?(1, MAX_RETURN_REASONS) &&
             reasons.all? { |reason| reason.is_a?(String) && reason.present? && reason.length <= MAX_RETURN_REASON_LENGTH }
    return ["wording.return_reasons must be 1 to #{MAX_RETURN_REASONS} reasons of up to #{MAX_RETURN_REASON_LENGTH} characters each"] unless listed
    return [] if reasons.uniq(&:downcase).size == reasons.size

    ["wording.return_reasons must not repeat a reason"]
  end

  def wording_text_problems(wording)
    WORDING_TEXT_LIMITS.filter_map do |key, limit|
      value = wording[key]
      next if value.nil?
      next "wording.#{key} must be text" unless value.is_a?(String)

      "wording.#{key} must be #{limit} characters or fewer" if value.length > limit
    end
  end

  def legal_problems(legal)
    return [] if legal.blank?
    return ["legal must be an object"] unless legal.is_a?(Hash)

    [
      entity_structure_problems(legal["entity_structure"]),
      registration_number_problems(legal["entity_structure"].to_s, legal["registration_number"].to_s.strip),
      gstin_problems(legal["gstin"].to_s.strip),
      text_problems("legal", legal, LEGAL_TEXT_FIELDS),
      email_problems("legal.customer_support_email", legal["customer_support_email"]),
      grievance_officer_problems(legal["grievance_officer"]),
    ].flatten
  end

  def entity_structure_problems(structure)
    return [] if structure.blank? || ALLOWED_ENTITY_STRUCTURES.include?(structure.to_s)

    ["legal.entity_structure must be one of: #{ALLOWED_ENTITY_STRUCTURES.join(', ')}"]
  end

  # Companies register with a CIN and LLPs with an LLPIN; other structures have no number to check.
  def registration_number_problems(structure, number)
    return [] if number.blank?

    case structure
    when "private_limited_company", "public_limited_company"
      return [] if number.match?(CIN_REGEX)

      ["legal.registration_number (CIN) must be a valid 21-character Corporate Identification Number (e.g. U74999MH2023PTC123456)"]
    when "limited_liability_partnership"
      return [] if number.match?(LLPIN_REGEX)

      ["legal.registration_number (LLPIN) must be a valid LLP Identification Number (e.g. AAA-1234)"]
    else
      []
    end
  end

  def gstin_problems(gstin)
    if gstin.present? && !gstin.match?(GSTIN_REGEX)
      ["legal.gstin must be a valid 15-character GSTIN (e.g. 27AAPFU0955K1ZV)"]
    elsif GstCalculator.demo_gstin?(gstin) && !GstCalculator.demo_gstin_allowed?
      ["legal.gstin is the example GSTIN; enter the store's own GST registration number"]
    else
      []
    end
  end

  def email_problems(path, email)
    return [] if email.blank? || email.to_s.match?(URI::MailTo::EMAIL_REGEXP)

    ["#{path} must be a valid email address"]
  end

  def grievance_officer_problems(officer)
    return [] if officer.blank?
    return ["legal.grievance_officer must be an object"] unless officer.is_a?(Hash)

    [email_problems("legal.grievance_officer.email", officer["email"]), text_problems("legal.grievance_officer", officer, OFFICER_TEXT_FIELDS)].flatten
  end
end
