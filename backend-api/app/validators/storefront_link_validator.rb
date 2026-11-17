# frozen_string_literal: true

# A link the storefront may send a shopper to from a banner, announcement or homepage section:
# a path on this store ("/collections/summer-sale") or an https:// address. Protocol-relative
# ("//evil.example"), javascript:, data: and plain http: links are refused.
#
#   validates :link_url, storefront_link: true, allow_blank: true
class StorefrontLinkValidator < ActiveModel::EachValidator
  INTERNAL_PATH = %r{\A/(?!/)[^\s"'<>\\]*\z}

  def self.valid_link?(value)
    return false unless value.is_a?(String) && value.length <= 500
    return true if value.match?(INTERNAL_PATH)

    uri = URI.parse(value)
    uri.is_a?(URI::HTTPS) && uri.host.present? && !value.match?(/\s/)
  rescue URI::InvalidURIError
    false
  end

  def validate_each(record, attribute, value)
    return if self.class.valid_link?(value)

    record.errors.add(attribute, options[:message] || "must be a path on this store (like /collections/sale) or an https:// link")
  end
end
