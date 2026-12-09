# frozen_string_literal: true

require "test_helper"

module Ai
  class CatalogSpellCorrectorTest < ActiveSupport::TestCase
    setup do
      @org = Organization.create!(name: "Spelling Store", slug: "spelling-#{SecureRandom.hex(4)}")
      add_product("Wireless Noise Cancelling Headphones", "Headphones")
      add_product("Portable Bluetooth Speaker", "Speakers")
      add_product("Slim Fit Stretch Jeans", "Jeans")
      add_product("Classic Crew Neck T-Shirt", "T-Shirts")
    end

    test "corrects misspelt words to the store's own spelling" do
      result = CatalogSpellCorrector.call(org_id: @org.id, text: "blutooth speakr")

      assert_equal "bluetooth speaker", result.text
      assert_equal({ "blutooth" => "bluetooth", "speakr" => "speaker" }, result.corrections)
    end

    test "allows one edit in short words and two in longer ones" do
      assert_equal "jeans", CatalogSpellCorrector.call(org_id: @org.id, text: "jeens").text
      assert_equal "headphones", CatalogSpellCorrector.call(org_id: @org.id, text: "headfones").text
      assert_equal "jxxns", CatalogSpellCorrector.call(org_id: @org.id, text: "jxxns").text, "two edits is too many for a five-letter word"
    end

    test "joins run-together words the catalogue hyphenates" do
      assert_equal "t-shirt", CatalogSpellCorrector.call(org_id: @org.id, text: "tshirt").text
    end

    test "leaves catalogue words, stop words, short words and words with digits alone" do
      result = CatalogSpellCorrector.call(org_id: @org.id, text: "slim jeans with 750w for him")

      assert_empty result.corrections
      assert_equal "slim jeans with 750w for him", result.text
    end

    test "takes the first letter as typed" do
      assert_empty CatalogSpellCorrector.call(org_id: @org.id, text: "peans").corrections
    end

    test "learns new products' words as soon as they are added" do
      assert_empty CatalogSpellCorrector.call(org_id: @org.id, text: "kurtha").corrections

      add_product("Cotton Straight Kurta", "Ethnic Wear")

      assert_equal({ "kurtha" => "kurta" }, CatalogSpellCorrector.call(org_id: @org.id, text: "kurtha").corrections)
    end

    test "uses only this store's active products" do
      other = Organization.create!(name: "Other Store", slug: "other-spelling-#{SecureRandom.hex(4)}")
      add_product("Ceramic Teapot", "Kitchen", org: other)
      add_product("Archived Saucepan", "Kitchen", status: "archived")

      assert_empty CatalogSpellCorrector.call(org_id: @org.id, text: "teapott saucepann").corrections
    end

    test "reads the refreshed word list and gives the same corrections as reading the products" do
      queries = ["blutooth speakr", "jeens", "headfones", "tshirt", "peans", "slim jeans with 750w for him", "teapott"]
      from_products = queries.map { |query| CatalogSpellCorrector.call(org_id: @org.id, text: query) }

      CatalogVocabulary.refresh(@org.id)

      assert CatalogVocabulary.ready?(@org.id)
      assert_equal(from_products, queries.map { |query| CatalogSpellCorrector.call(org_id: @org.id, text: query) })
    end

    test "suggests a new product's words once the word list has been refreshed" do
      CatalogVocabulary.refresh(@org.id)
      add_product("Cotton Straight Kurta", "Ethnic Wear")

      assert_empty CatalogSpellCorrector.call(org_id: @org.id, text: "kurtha").corrections

      CatalogVocabulary.refresh(@org.id)

      assert_equal({ "kurtha" => "kurta" }, CatalogSpellCorrector.call(org_id: @org.id, text: "kurtha").corrections)
    end

    test "does not depend on the database's trigram threshold setting" do
      CatalogVocabulary.refresh(@org.id)
      Product.connection.execute("SET LOCAL pg_trgm.similarity_threshold = 0.9")

      assert_equal "bluetooth", CatalogSpellCorrector.call(org_id: @org.id, text: "blutooth").text
    end

    private

    def add_product(name, category_name, org: @org, status: "active")
      category = Category.find_or_create_by!(name: category_name, org_id: org.id)
      Product.create!(organization: org, category: category, name: name, status: status,
                      variants_attributes: [{ name: "Standard", sku: "SPELL-#{SecureRandom.hex(4)}", price: 100, stock: 1, is_active: true }])
    end
  end
end
