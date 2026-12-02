class ProductAttribute < ApplicationRecord
  belongs_to :product

  # Shown on the product page as Specifications ("Material: Cotton"); also read by search,
  # collection rules and the shopping assistant.
  KEY_MAX_LENGTH = 60
  VALUE_MAX_LENGTH = 250

  normalizes :key, :value, with: ->(text) { text.to_s.squish }

  validates :key, presence: true, length: { maximum: KEY_MAX_LENGTH }
  validates :value, presence: true, length: { maximum: VALUE_MAX_LENGTH }

  after_commit :refresh_product_search_terms, on: [:create, :update, :destroy]
  after_commit :sync_parent_product_embedding, on: [:create, :update, :destroy]

  private

  # Attributes are part of the product's search terms.
  def refresh_product_search_terms
    return unless destroyed? || previously_new_record? || saved_change_to_key? || saved_change_to_value?

    Product.refresh_search_terms(product_id)
  end

  def sync_parent_product_embedding
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?

    target_product = product || Product.find_by(id: product_id)
    return unless target_product&.embedding_eligible?

    if destroyed? || previously_new_record? || saved_change_to_key? || saved_change_to_value?
      GenerateProductEmbeddingJob.perform_later(target_product.id)
    end
  end
end
