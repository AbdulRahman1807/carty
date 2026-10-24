class ProductAttribute < ApplicationRecord
  belongs_to :product

  validates :key, presence: true
  validates :value, presence: true

  after_commit :sync_parent_product_embedding, on: [:create, :update, :destroy]

  private

  def sync_parent_product_embedding
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?

    target_product = product || Product.find_by(id: product_id)
    return unless target_product&.embedding_eligible?

    if destroyed? || previously_new_record? || saved_change_to_key? || saved_change_to_value?
      GenerateProductEmbeddingJob.perform_later(target_product.id)
    end
  end
end
