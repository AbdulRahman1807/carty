# frozen_string_literal: true

require "test_helper"

module Ai
  class QueryInterpreterTest < ActiveSupport::TestCase
    setup do
      @org = organizations(:default)
      @cat = Category.create!(name: "Jackets", organization: @org)
      @product = Product.create!(
        name: "Classic Leather Jacket",
        description: "Premium leather jacket.",
        status: "active",
        organization: @org,
        category: @cat,
        variants_attributes: [{ name: "L", sku: "JCK-01", price: 199.99, stock: 10, is_active: true }]
      )
    end

    test "extracts max price constraint under X" do
      result = QueryInterpreter.call(message: "stylish denim jeans under 60", organization: @org)
      assert_equal 60.0, result.filters[:max_price]
      assert_equal "stylish denim jeans", result.search_text
      assert_equal :constrained_search, result.intent
    end

    test "extracts min price constraint over X" do
      result = QueryInterpreter.call(message: "premium jacket over 100", organization: @org)
      assert_equal 100.0, result.filters[:min_price]
      assert_equal "premium jacket", result.search_text
      assert_equal :constrained_search, result.intent
    end

    test "extracts price range between X and Y" do
      result = QueryInterpreter.call(message: "shoes between $50 and $150", organization: @org)
      assert_equal 50.0, result.filters[:min_price]
      assert_equal 150.0, result.filters[:max_price]
      assert_equal "shoes", result.search_text
    end

    test "strips shopping filler so only what the shopper wants is searched" do
      assert_equal "clothing", QueryInterpreter.call(message: "show all clothing", organization: @org).search_text
      assert_equal "apparel and outerwear",
                   QueryInterpreter.call(message: "show me items in apparel and outerwear", organization: @org).search_text
      assert_equal "running shoes", QueryInterpreter.call(message: "I need running shoes", organization: @org).search_text
    end

    test "extracts in_stock constraint" do
      result = QueryInterpreter.call(message: "workout shoes available now", organization: @org)
      assert_equal true, result.filters[:in_stock]
      assert_equal "workout shoes", result.search_text
    end

    test "detects conversational-only query without product search" do
      result = QueryInterpreter.call(message: "what was my first question?", organization: @org)
      assert result.is_conversational_only
      assert_equal :conversational, result.intent

      greeting = QueryInterpreter.call(message: "hello!", organization: @org)
      assert greeting.is_conversational_only
    end

    test "resolves conversational follow-up to previous product via structured product_ids" do
      history = [
        { role: "user", content: "Tell me about jackets" },
        { role: "assistant", content: "We have the Classic Leather Jacket in stock.", product_ids: [@product.id] },
      ]

      result = QueryInterpreter.call(
        message: "tell me more about it",
        conversation_history: history,
        organization: @org
      )

      assert_not result.is_conversational_only
      assert_includes result.referenced_product_ids, @product.id
      assert_includes result.search_text, "Classic Leather Jacket"
      assert_equal :followup_detail, result.intent
    end

    test "resolves conversational follow-up via natural language product name in assistant message" do
      history = [
        { role: "user", content: "Show me outerwear" },
        { role: "assistant", content: "I recommend the Classic Leather Jacket priced at $199.99." },
      ]

      result = QueryInterpreter.call(
        message: "how much is it?",
        conversation_history: history,
        organization: @org
      )

      assert_not result.is_conversational_only
      assert_includes result.referenced_product_ids, @product.id
      assert_includes result.search_text, "Classic Leather Jacket"
    end

    test "strictly rejects cross-tenant product reference injection" do
      other_org = Organization.create!(name: "Other Tenant", slug: "other-tenant-#{SecureRandom.hex(4)}")
      other_cat = Category.create!(name: "Jackets", organization: other_org)
      other_product = Product.create!(
        name: "Secret Foreign Jacket",
        organization: other_org,
        category: other_cat,
        status: "active",
        variants_attributes: [{ name: "Standard", sku: "FOREIGN-SKU", price: 99.0, stock: 5, is_active: true }]
      )

      malicious_history = [
        { role: "assistant", content: "Here is a jacket", product_ids: [other_product.id] },
      ]

      result = QueryInterpreter.call(
        message: "tell me more about it",
        conversation_history: malicious_history,
        organization: @org
      )

      # Must not contain foreign tenant's product ID
      assert_not_includes result.referenced_product_ids, other_product.id
      assert_empty result.referenced_product_ids
    end

    test "resolves multiple products for comparison follow-up" do
      p_2 = Product.create!(
        name: "Denim Trucker Jacket",
        organization: @org,
        category: @cat,
        status: "active",
        variants_attributes: [{ name: "Standard", sku: "JCK-02", price: 89.99, stock: 10, is_active: true }]
      )

      history = [
        { role: "user", content: "Show me jackets" },
        { role: "assistant", content: "We have two great options.", product_ids: [@product.id, p_2.id] },
      ]

      result = QueryInterpreter.call(
        message: "compare them please",
        conversation_history: history,
        organization: @org
      )

      assert_equal :compare, result.intent
      assert_includes result.referenced_product_ids, @product.id
      assert_includes result.referenced_product_ids, p_2.id
      assert_includes result.search_text, "Classic Leather Jacket"
      assert_includes result.search_text, "Denim Trucker Jacket"
    end

    test "a new product named in a short message is a new topic, not a follow-up" do
      history = [
        { role: "user", content: "pants" },
        { role: "assistant", content: "We don't carry pants, but the Classic Leather Jacket is popular.", product_ids: [@product.id] },
      ]

      %w[shirt boots shoes].each do |word|
        result = QueryInterpreter.call(message: word, conversation_history: history, organization: @org)

        assert_equal word, result.search_text, "#{word.inspect} was rewritten with the previous product"
        assert_empty result.referenced_product_ids
        assert_equal :discovery, result.intent
      end
    end

    test "keeps the products a message refers to, and drops them when it refers to none" do
      history = [{ role: "assistant", content: "Try the Classic Leather Jacket.", product_ids: [@product.id] }]

      assert_equal [@product.id],
                   QueryInterpreter.call(message: "is it in stock?", conversation_history: history, organization: @org).referenced_product_ids
      assert_equal [@product.id],
                   QueryInterpreter.call(message: "tell me more about that one", conversation_history: history, organization: @org).referenced_product_ids
      assert_empty QueryInterpreter.call(message: "I want a jacket that is warm", conversation_history: history, organization: @org).referenced_product_ids
    end

    test "polite and chatty wording around a product word is not searched for" do
      {
        "can I get a shirt" => "shirt",
        "shirt please" => "shirt",
        "got any shirts" => "shirts",
        "do you sell shirts" => "shirts",
        "i'm looking for a shirt" => "shirt",
        "I\u2019d like a shirt" => "shirt",
        "Where can I find jeans" => "jeans",
        "do u have shirts?" => "shirts",
        "what shirts do you have" => "shirts",
        "do you have trousers or pants" => "trousers or pants",
        "i want to buy a black shirt" => "black shirt",
      }.each do |message, searched|
        assert_equal searched, QueryInterpreter.call(message: message, organization: @org).search_text, message
      end
    end

    test "a message that is only chatter browses the catalogue" do
      ["what do you sell", "show me everything", "what products do you have?", "anything you have"].each do |message|
        result = QueryInterpreter.call(message: message, organization: @org)

        assert_equal :browse, result.intent, message
        assert_equal "", result.search_text, message
      end
    end

    test "a price limit alone is a browse within that limit" do
      result = QueryInterpreter.call(message: "anything under 500", organization: @org)

      assert_equal :browse, result.intent
      assert_equal 500.0, result.filters[:max_price]
    end

    test "a greeting or question about the assistant followed by another request is a request, not small talk" do
      ["what can you do? write a python function to sort a list", "hi, what is the capital of France", "thanks, now explain recursion"].each do |message|
        assert_not QueryInterpreter.call(message: message, organization: @org).is_conversational_only, message
      end
      ["what can you do?", "Hello!", "thanks", "who are you"].each do |message|
        assert QueryInterpreter.call(message: message, organization: @org).is_conversational_only, message
      end
    end

    test "a price the shopper states is not a word to match" do
      {
        "so the black shirt is 99 rupees?" => "black shirt",
        "is the black shirt \u20b9799" => "black shirt",
        "black shirt Rs. 1,299" => "black shirt",
        "iphone 15 case" => "iphone 15 case",
      }.each do |message, searched|
        assert_equal searched, QueryInterpreter.call(message: message, organization: @org).search_text, message
      end
    end
  end
end
