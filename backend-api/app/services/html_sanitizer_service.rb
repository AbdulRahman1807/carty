# app/services/html_sanitizer_service.rb
# frozen_string_literal: true

require "nokogiri"

class HtmlSanitizerService
  ALLOWED_TAGS = %w[
    p br strong b em i u s strike
    ul ol li
    h1 h2 h3 h4 h5 h6
    blockquote hr
    a span div
    table thead tbody tr th td
  ].freeze

  ALLOWED_ATTRIBUTES = %w[
    href title target rel class id
  ].freeze

  DANGEROUS_SELECTORS = "script, style, iframe, object, embed, svg, math, form, input, base, link, meta, applet".freeze

  class << self
    # Sanitizes untrusted rich-text HTML into a safe, well-formed HTML snippet.
    # Uses structural DOM parsing (Nokogiri) + Rails SafeListSanitizer.
    # Eliminates regular-expression ReDoS risks and quote mangling.
    def sanitize(raw_html)
      return "" if raw_html.blank?

      # 1. Structural DOM parse using Nokogiri to safely remove dangerous element subtrees
      fragment = Nokogiri::HTML.fragment(raw_html.to_s)
      fragment.css(DANGEROUS_SELECTORS).remove

      # 2. Use Rails SafeListSanitizer to strictly enforce allowed tags, attributes, and safe URI schemes
      sanitizer = Rails::Html::SafeListSanitizer.new
      sanitized_html = sanitizer.sanitize(
        fragment.to_html,
        tags: ALLOWED_TAGS,
        attributes: ALLOWED_ATTRIBUTES
      )

      # 3. Structural DOM post-processing: strip protocol-relative URLs and enforce rel="noopener noreferrer"
      clean_fragment = Nokogiri::HTML.fragment(sanitized_html)
      clean_fragment.css("a").each do |link|
        href = link["href"].to_s.strip
        # Strip protocol-relative URLs (e.g. //attacker.com or /\attacker.com) and residual dangerous schemes
        if href.start_with?("//", "/\\", "\\\\") || href.match?(/\A(?:javascript|data|vbscript):/i)
          link.remove_attribute("href")
        end

        if link["target"] == "_blank"
          current_rel = link["rel"].to_s.split(/\s+/).reject(&:empty?)
          current_rel |= %w[noopener noreferrer]
          link["rel"] = current_rel.join(" ")
        end
      end

      clean_fragment.to_html
    end

    # Strips all HTML tags and collapses whitespace, returning clean plain text.
    # Useful for text-only contexts like search indices, RAG vector embeddings, and chat cards.
    def strip_tags(raw_html)
      return "" if raw_html.blank?

      fragment = Nokogiri::HTML.fragment(raw_html.to_s)
      fragment.css(DANGEROUS_SELECTORS).remove

      # Insert spaces after block elements so words do not concatenate
      fragment.css("p, div, h1, h2, h3, h4, h5, h6, li, tr, th, td, blockquote, br").each do |node|
        node.after(" ")
      end

      Rails::Html::FullSanitizer.new.sanitize(fragment.to_html).squish
    end

    # What someone typed, kept to be shown as text: tags removed as above, without the entities
    # that leaves for & and <. Repeated until nothing changes, so that markup typed as entities
    # is removed too instead of coming back as markup.
    def plain_text(raw_html)
      loop do
        text = Nokogiri::HTML5.fragment(strip_tags(raw_html)).text
        return text if text == raw_html

        raw_html = text
      end
    end
  end
end
