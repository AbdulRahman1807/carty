# frozen_string_literal: true

module Ai
  # Seeds a throwaway store from the rows of an evaluation file (name, category, description,
  # attributes, variants) and embeds it with the given provider, the way the app indexes a real
  # one. Used by the chat evaluation and the retrieval benchmark; run it inside a transaction that
  # is rolled back.
  module EvalCatalog
    module_function

    # Returns { product name => Product }.
    def seed(organization, rows, embedding_provider)
      categories = Hash.new { |hash, name| hash[name] = Category.create!(name: name, organization: organization) }
      products = rows.to_h do |row|
        product = Product.create!(
          name: row["name"], description: row["description"], status: "active", organization: organization,
          category: categories[row["category"]],
          variants_attributes: row["variants"].each_with_index.map do |v, i|
            { name: v["name"], sku: "EVAL-#{SecureRandom.hex(3)}-#{i}", price: v["price"], stock: v["stock"], is_active: true }
          end,
          product_attributes_attributes: (row["attributes"] || {}).map { |key, value| { key: key, value: value } }
        )
        [row["name"], product]
      end
      Product.refresh_search_terms(products.values.map(&:id))
      products.each_value { |product| embed(product.reload, embedding_provider) }
      products
    end

    def embed(product, provider)
      document = ProductDocumentBuilder.build(product)
      product.update_columns( # rubocop:disable Rails/SkipsModelValidations -- evaluation fixtures, no embedding job
        embedding: provider.generate_embedding(document, input_type: :document),
        embedding_source_hash: ProductDocumentBuilder.source_hash_for_text(document),
        embedding_model: provider.model_id,
        embedded_at: Time.current
      )
    end
  end
end
