# frozen_string_literal: true

# /sitemap.xml and /robots.txt for search engines (nginx sends both paths here).
class SeoController < ApplicationController
  allow_unauthenticated_access
  # Crawlers must always get an answer: a 4xx robots.txt reads as "crawl everything". These two
  # files describe this deployment's store whatever headers the request carries, so the API's
  # store resolution (which refuses draft stores) is skipped; a draft store gets "Disallow: /".
  skip_before_action :resolve_store!

  # Pages crawlers have no reason to visit, as on most stores: the admin, the shopper's own
  # pages, checkout, and search/filter variations of the listing.
  PRIVATE_PATHS = %w[/admin /api/ /cart /checkout /order-confirmation /profile /login /register
                     /forgot-password /reset-password /accept-invite /verify-email].freeze

  # GET /sitemap.xml
  def sitemap
    sitemap = Sitemap.new(current_store)
    expires_in 1.hour, public: true
    return unless stale?(etag: sitemap.cache_key, public: true)

    render xml: sitemap.to_xml
  end

  # GET /robots.txt
  def robots
    expires_in 1.hour, public: true
    render plain: robots_txt, content_type: "text/plain"
  end

  private

  def current_store
    @current_store ||= Organization.current_store
  end

  def robots_txt
    base = Rails.configuration.client_url.to_s.chomp("/")
    # A store that isn't open yet asks every crawler to stay out.
    return "User-agent: *\nDisallow: /\n" unless current_store.published? && current_store.is_active?

    lines = ["User-agent: *"]
    lines += PRIVATE_PATHS.map { |path| "Disallow: #{path}" }
    lines += ["Disallow: /*?*search=", "Disallow: /*?*sort=", "", "Sitemap: #{base}/sitemap.xml"]
    "#{lines.join("\n")}\n"
  end
end
