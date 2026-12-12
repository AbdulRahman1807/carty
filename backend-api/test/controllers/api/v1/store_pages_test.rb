# frozen_string_literal: true

require "test_helper"

# The store's own About and FAQ pages: written by the team, served only once they have content.
class Api::V1::StorePagesTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin)
    @customer = users(:customer)
    @org = organizations(:default)
  end

  def save_pages(user: @admin, **params)
    put "/api/v1/admin/store_pages", params: params, headers: auth_headers_for(user), as: :json
  end

  test "both pages keep what was typed, without HTML entities" do
    save_pages(about: "Fish & chips <3, 5 < 6", faq: [{ question: "Is 5 < 6?", answer: "Yes & no" }])

    assert_response :success
    get "/api/v1/store_pages", as: :json
    assert_equal "Fish & chips <3, 5 < 6", response.parsed_body.dig("data", "about")
    assert_equal [{ "question" => "Is 5 < 6?", "answer" => "Yes & no" }], response.parsed_body.dig("data", "faq")
  end

  test "the About text and FAQ answers keep their paragraphs; questions stay on one line" do
    save_pages(about: "We began in 2019.\n\nWe ship from Pune.", faq: [{ question: "Do you\nship?", answer: "Yes.\nWithin India." }])

    assert_response :success
    get "/api/v1/store_pages", as: :json
    assert_equal "We began in 2019.\n\nWe ship from Pune.", response.parsed_body.dig("data", "about")
    assert_equal [{ "question" => "Do you ship?", "answer" => "Yes.\nWithin India." }], response.parsed_body.dig("data", "faq")
  end

  test "nothing is published until something is written" do
    get "/api/v1/store_pages", as: :json

    assert_response :success
    assert_equal({ "about" => nil, "faq" => [] }, response.parsed_body["data"])
    assert_equal({ "about" => false, "faq" => false }, PublicStorefrontConfig.new(@org.reload).as_json[:pages])
  end

  test "the team writes both pages; shoppers read them, as plain text, and the config says they exist" do
    save_pages(about: "<b>We</b> make shirts.", faq: [{ question: "Do you ship abroad?", answer: "Not yet." }, { question: " ", answer: "" }])

    assert_response :success
    get "/api/v1/store_pages", as: :json
    assert_equal "We make shirts.", response.parsed_body.dig("data", "about")
    assert_equal [{ "question" => "Do you ship abroad?", "answer" => "Not yet." }], response.parsed_body.dig("data", "faq")
    assert_equal({ "about" => true, "faq" => true }, PublicStorefrontConfig.new(@org.reload).as_json[:pages])
    assert_equal ["store_content.updated"], ActivityEvent.where(org_id: @org.id).pluck(:action).grep(/store_content/)
  end

  test "emptying a page takes it down, and saving only one page leaves the other alone" do
    save_pages(about: "About us", faq: [{ question: "Q?", answer: "A." }])
    save_pages(about: "")
    assert_equal({ "about" => false, "faq" => true }, StorePage.published_for(@org.id))

    save_pages(faq: [])
    assert_equal({ "about" => false, "faq" => false }, StorePage.published_for(@org.id))
  end

  test "limits: too many questions, a question without an answer, and over-long text are refused, saving nothing" do
    save_pages(about: "Kept?", faq: Array.new(31) { |i| { question: "Q#{i}", answer: "A" } })
    assert_response :unprocessable_entity
    save_pages(faq: [{ question: "Only a question", answer: "" }, { question: "Q", answer: "x" * 2001 }])
    assert_response :unprocessable_entity
    save_pages(about: "x" * 10_001)
    assert_response :unprocessable_entity

    assert_equal 0, StorePage.where(org_id: @org.id).count
  end

  test "only the store team edits the pages" do
    save_pages(about: "Hello", user: @customer)
    assert_response :forbidden
    put "/api/v1/admin/store_pages", params: { about: "Hello" }, as: :json
    assert_response :unauthorized
    assert_equal 0, StorePage.count
  end
end
