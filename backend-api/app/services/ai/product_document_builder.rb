# frozen_string_literal: true

require "digest"

module Ai
  # Converts an active product into a normalized, deterministic text representation
  # suitable for vector embedding and change detection.
  #
  # Rules & Guardrails:
  # - Volatile fields (prices, stock quantities) are strictly excluded; these belong to SQL filters.
  # - Inactive and archived products are ineligible for embedding document construction.
  # - User/customer data, reviews, and authentication secrets are strictly excluded.
  # - Whitespace is normalized and attributes/variants are sorted deterministically.
  class ProductDocumentBuilder
    class IneligibleProductError < StandardError; end

    MAX_DESCRIPTION_LENGTH = 4000

    # Scope helper for batch embedding generation to prevent N+1 queries.
    def self.batch_scope(base_scope = Product.all)
      base_scope.includes(:category, :product_attributes, :variants)
    end

    # Returns true if the product is eligible for embedding (active and persisted).
    def self.eligible?(product)
      product.present? && product.persisted? && product.status.to_s.downcase == "active"
    end

    # Builds the normalized document string for an eligible product.
    # Returns nil if the product is not eligible.
    def self.build(product)
      new(product).build
    end

    # Builds the document string or raises IneligibleProductError if ineligible.
    def self.build!(product)
      new(product).build!
    end

    # Computes the deterministic SHA256 hash of the normalized document string.
    # Returns nil if the product is ineligible or produces an empty document.
    def self.source_hash(product)
      doc = build(product)
      source_hash_for_text(doc)
    end

    # Computes SHA256 hex digest for a given text string.
    def self.source_hash_for_text(text)
      return nil if text.blank?

      Digest::SHA256.hexdigest(text)
    end

    attr_reader :product

    def initialize(product)
      @product = product
    end

    def eligible?
      self.class.eligible?(product)
    end

    def build!
      raise IneligibleProductError, "Product ##{product&.id} is ineligible for embedding (status: #{product&.status})" unless eligible?

      construct_document
    end

    def build
      return nil unless eligible?

      construct_document
    end

    def source_hash
      self.class.source_hash_for_text(build)
    end

    private

    def construct_document
      sections = []

      # 1. Product Title / Name (Required)
      name = normalize_whitespace(product.name)
      sections << "Title: #{name}" if name.present?

      # 2. Category Hierarchy (Breadcrumb)
      category_path = build_category_path
      sections << "Category: #{category_path}" if category_path.present?

      # 3. Product Description (Optional - stripped of HTML markup and truncated at MAX_DESCRIPTION_LENGTH)
      raw_desc = HtmlSanitizerService.strip_tags(product.description)
      description = normalize_whitespace(raw_desc)
      if description.present?
        description = description[0...MAX_DESCRIPTION_LENGTH].strip if description.length > MAX_DESCRIPTION_LENGTH
        sections << "Description: #{description}"
      end

      # 4. Product Attributes (e.g., Material, Color, Fit) - sorted deterministically
      attributes_text = build_attributes_text
      sections << "Attributes: #{attributes_text}" if attributes_text.present?

      # 5. Active Variant Names (Descriptors only - prices/stock strictly excluded)
      variants_text = build_variants_text
      sections << "Variants: #{variants_text}" if variants_text.present?

      sections.join("\n")
    end

    def build_category_path
      cat = product.category
      return nil unless cat

      names = []
      current = cat
      visited_ids = Set.new

      # Traverse category hierarchy upwards towards root
      while current && !visited_ids.include?(current.id)
        visited_ids.add(current.id)
        cleaned = normalize_whitespace(current.name)
        names.unshift(cleaned) if cleaned.present?
        current = current.parent
      end

      names.join(" > ").presence
    end

    def build_attributes_text
      attrs = product.product_attributes
      return nil if attrs.blank?

      # Sort deterministically by key, then value
      sorted_attrs = attrs.map do |attr|
        k = normalize_whitespace(attr.key)
        v = normalize_whitespace(attr.value)
        [k, v]
      end.reject { |k, v| k.blank? || v.blank? }
         .sort_by { |k, v| [k.downcase, v.downcase] }

      return nil if sorted_attrs.empty?

      sorted_attrs.map { |k, v| "#{k}: #{v}" }.join("; ")
    end

    def build_variants_text
      # Only include active variants; sort deterministically
      active_variants = product.variants.select { |v| v.is_active? && !v.marked_for_destruction? }
      return nil if active_variants.blank?

      # Extract sanitized variant names; strip and sort
      names = active_variants.map { |v| normalize_whitespace(v.name) }
                             .compact
                             .reject(&:blank?)
                             .sort_by(&:downcase)
                             .uniq

      return nil if names.empty?

      names.join(", ")
    end

    def normalize_whitespace(str)
      return nil if str.blank?

      # Strip HTML markup and normalize non-breaking spaces
      cleaned = str.to_s.gsub(/<[^>]+>/, " ").gsub(/&nbsp;|\u00a0/i, " ")
      cleaned.gsub(/\s+/, " ").strip.presence
    end
  end
end
