# frozen_string_literal: true

require "test_helper"

class SentryReportingTest < ActiveSupport::TestCase
  Request = Struct.new(:url, :query_string)
  Event = Struct.new(:request)

  test "one-time tokens in URL paths are filtered before an error is sent" do
    {
      "https://shop.example.com/api/v1/passwords/abc123" => "https://shop.example.com/api/v1/passwords/[Filtered]",
      "https://shop.example.com/api/v1/team_invitations/tok_9" => "https://shop.example.com/api/v1/team_invitations/[Filtered]",
      "https://shop.example.com/api/v1/order_reviews/eyJhb.cd/reviews/7" => "https://shop.example.com/api/v1/order_reviews/[Filtered]/reviews/7",
      "https://shop.example.com/api/v1/orders/42" => "https://shop.example.com/api/v1/orders/42",
    }.each do |url, expected|
      assert_equal expected, SentryReporting.scrub(Event.new(Request.new(url))).request.url
    end
  end

  test "query strings are removed before an error is sent" do
    request = Request.new("https://shop.example.com/api/v1/orders/lookup?email=a%40b.test", "email=a%40b.test")
    scrubbed = SentryReporting.scrub(Event.new(request)).request

    assert_equal "https://shop.example.com/api/v1/orders/lookup", scrubbed.url
    assert_nil scrubbed.query_string
  end

  test "events without a request (background jobs) pass through" do
    event = Event.new(nil)
    assert_same event, SentryReporting.scrub(event)
  end

  test "tests never send errors, even with a DSN in .env" do
    assert_not Sentry.initialized?
  end
end
