# frozen_string_literal: true

# "Make this a field": the ordinary specifications of one name become values of a field, which is
# new, or one the store already has under that name. A value that can't be one (it doesn't fit the
# field, or the product already has a value) stays as it is and is reported. #preview changes nothing.
class ProductFieldLinking
  # How many of the values left behind are listed; unlinked_count covers them all.
  MAX_LISTED = 100

  attr_reader :field

  # The names ordinary specifications use, each once however it was typed, in its commonest
  # spelling, with the field that already has the name.
  def self.other_names(org_id)
    fields = ProductField.where(org_id: org_id).pluck(:label, :id).to_h { |label, id| [label.downcase, id] }
    rows(org_id).pluck(:key, :product_id).group_by { |key, _| key.downcase }.sort.map do |name, used|
      { name: commonest(used.map(&:first)), products_count: used.map(&:last).uniq.size, field_id: fields[name] }
    end
  end

  def self.rows(org_id)
    ProductAttribute.joins(:product).where(products: { org_id: org_id }, product_field_id: nil)
  end

  def self.commonest(spellings)
    ProductField.merged_spellings(spellings).first
  end

  # field: a ProductField, saved or not. category_ids: the categories to offer a new one in.
  def initialize(field, name, category_ids: nil, add_values_as_choices: false)
    @field = field
    @category_ids = category_ids
    @rows = self.class.rows(field.org_id).where("lower(product_attributes.key) = ?", name.to_s.squish.downcase)
                .includes(:product).order(:id).to_a
    # A new pick list is made of the values there are.
    add_choices if field.kind == "pick_list" && (field.new_record? || add_values_as_choices)
  end

  delegate :any?, to: :@rows

  def preview
    field.valid?
    plan
    result
  end

  # Saves the field and links what can be; false, changing nothing, when the field can't be saved.
  def apply!
    saved = ProductField.transaction do
      next false unless field.save

      field.assign_categories!(@category_ids) if @category_ids
      link
      yield if block_given?
      true
    end
    field.reindex_products if saved
    saved
  end

  def result
    { field: { label: field.label, kind: field.kind, choices: field.choices, unit: field.unit },
      linked_count: @links.size, unlinked_count: @unlinked.size, unlinked: @unlinked.first(MAX_LISTED), }
  end

  private

  def add_choices
    lacking = @rows.map(&:value).reject { |value| field.choices.any? { |choice| choice.casecmp?(value) } }
    field.choices = field.choices + ProductField.merged_spellings(lacking)
  end

  # Which rows become values of the field (with the spelling it keeps), and why the others don't.
  def plan
    taken = field.new_record? ? Set.new : field.product_attributes.pluck(:product_id).to_set
    @links = []
    @unlinked = []
    @rows.each do |row|
      stored = field.stored_value(row.value)
      reason = if taken.include?(row.product_id) then "already has a value for this field"
      elsif !stored then field.requirement
      end
      next leave(row, reason) if reason

      taken << row.product_id
      @links << [row, stored]
    end
  end

  def leave(row, reason)
    @unlinked << { product_id: row.product_id, product_name: row.product.name, value: row.value, reason: reason }
  end

  # One statement per spelling, so nothing is re-indexed row by row: the field does that once.
  def link
    plan
    @links.group_by(&:last).each do |value, pairs|
      # rubocop:disable Rails/SkipsModelValidations -- the values were checked against the field in #plan
      ProductAttribute.where(id: pairs.map { |row, _| row.id })
                      .update_all(product_field_id: field.id, key: field.label, value: value, updated_at: Time.current)
      # rubocop:enable Rails/SkipsModelValidations
    end
  end
end
