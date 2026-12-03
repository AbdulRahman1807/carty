# frozen_string_literal: true

# Writes one product's current row to the Typesense index, or removes it once the product is
# gone. Safe to run any number of times.
class SyncProductSearchIndexJob < ApplicationJob
  queue_as :default

  retry_on Typesense::Error, Faraday::Error, attempts: 5, wait: :polynomially_longer

  def perform(product_id)
    return unless ProductSearchIndex.enabled?

    product = Product.find_by(id: product_id)
    if product
      ProductSearchIndex.index(product)
    else
      ProductSearchIndex.delete(product_id)
    end
  end
end
