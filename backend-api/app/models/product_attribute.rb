class ProductAttribute < ApplicationRecord
  belongs_to :product
  # Set when the row holds the value of one of the store's fields; its name is then the field's label.
  belongs_to :product_field, optional: true

  # Shown on the product page as Specifications ("Material: Cotton"); also read by search,
  # collection rules and the shopping assistant.
  KEY_MAX_LENGTH = 60
  VALUE_MAX_LENGTH = 250

  normalizes :key, :value, with: ->(text) { text.to_s.squish }

  before_validation :keep_in_step_with_field, if: :product_field

  validate :field_still_exists, if: :product_field_id
  validate :field_belongs_to_the_products_store, :value_fits_the_field, if: :product_field
  validates :key, presence: true, length: { maximum: KEY_MAX_LENGTH }
  validates :value, presence: true, length: { maximum: VALUE_MAX_LENGTH }

  after_commit :refresh_product_search_terms, on: [:create, :update, :destroy]
  after_commit :sync_parent_product_embedding, on: [:create, :update, :destroy]

  private

  # A linked row renamed by hand is no longer the field's value: it becomes an ordinary one.
  # A linked one takes the field's name, and its spelling of the value.
  def keep_in_step_with_field
    self.value = product_field.stored_value(value) || value
    if persisted? && key_changed? && !key.casecmp?(product_field.label)
      self.product_field = nil
    else
      self.key = product_field.label
    end
  end

  def field_still_exists
    errors.add(:base, "That product field no longer exists") unless product_field
  end

  # Whether the field applies to the product's category is not checked: a value kept from the
  # category the product was in before stays.
  def value_fits_the_field
    return if value.blank? || product_field.stored_value(value)

    errors.add(:value, "for #{product_field.label} #{product_field.requirement}")
  end

  def field_belongs_to_the_products_store
    errors.add(:product_field, "must belong to the same organization") if product && product_field.org_id != product.org_id
  end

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
