# frozen_string_literal: true

require "test_helper"

module Ai
  class CatalogVocabularyTest < ActiveSupport::TestCase
    setup do
      @org = Organization.create!(name: "Vocabulary Store", slug: "vocabulary-#{SecureRandom.hex(4)}")
      @jacket = add_product("Waxed Cotton Jacket")
      add_product("Cotton Shirt")
    end

    test "holds each word of the active products with the number of products using it" do
      CatalogVocabulary.refresh(@org.id)

      assert_equal 2, word("cotton").nentry
      assert_equal 1, word("jacket").nentry
      assert_equal 1, word("shirt").nentry
    end

    test "has no row before a store's first refresh" do
      assert_not CatalogVocabulary.ready?(@org.id)
    end

    test "follows the catalogue: new words are added, counts updated, unused words removed" do
      CatalogVocabulary.refresh(@org.id)
      add_product("Linen Shirt")
      @jacket.update!(status: "archived")
      CatalogVocabulary.refresh(@org.id)

      assert_equal 1, word("cotton").nentry
      assert_equal 2, word("shirt").nentry
      assert_equal 1, word("linen").nentry
      assert_nil word("jacket")
      assert_nil word("waxed")
    end

    test "leaves rows that are already right untouched" do
      CatalogVocabulary.refresh(@org.id)
      ids = CatalogWord.where(org_id: @org.id).order(:id).pluck(:id)

      assert_equal ids.size, CatalogVocabulary.refresh(@org.id)
      assert_equal ids, CatalogWord.where(org_id: @org.id).order(:id).pluck(:id)
    end

    test "keeps each store's words apart" do
      other = Organization.create!(name: "Other Vocabulary Store", slug: "other-vocabulary-#{SecureRandom.hex(4)}")
      add_product("Ceramic Teapot", org: other)
      CatalogVocabulary.refresh(@org.id)
      CatalogVocabulary.refresh(other.id)

      assert_nil word("teapot")
      assert_equal 1, word("teapot", org: other).nentry
      CatalogVocabulary.refresh(@org.id)

      assert_equal 1, word("teapot", org: other).nentry
    end

    test "a store with no active products ends with no words" do
      CatalogVocabulary.refresh(@org.id)
      Product.where(org_id: @org.id).update_all(status: "archived")

      assert_equal 0, CatalogVocabulary.refresh(@org.id)
      assert_not CatalogVocabulary.ready?(@org.id)
    end

    private

    def word(text, org: @org)
      CatalogWord.find_by(org_id: org.id, word: text)
    end

    def add_product(name, org: @org)
      category = Category.find_or_create_by!(name: "Clothing", org_id: org.id)
      Product.create!(organization: org, category: category, name: name, status: "active",
                      variants_attributes: [{ name: "Standard", sku: "VOCAB-#{SecureRandom.hex(4)}", price: 100, stock: 1, is_active: true }])
    end
  end
end
