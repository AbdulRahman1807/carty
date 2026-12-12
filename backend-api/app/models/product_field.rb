# frozen_string_literal: true

# A field the store defines for its products ("Blade steel", "Size"). Products offer it when it is
# for all products, or assigned to their category or one above it. Its values are specifications
# (ProductAttribute) linked to it, which are named by its label; a specification with no field is
# an ordinary "other" one.
class ProductField < ApplicationRecord
  KINDS = %w[text pick_list number].freeze
  # Digits only, with an optional decimal part; the unit is the field's.
  NUMBER_FORMAT = /\A-?\d+(?:\.\d+)?\z/
  UNIT_MAX_LENGTH = 20
  # How many product names an error about them lists.
  NAMED_IN_ERRORS = 5

  belongs_to :organization, foreign_key: :org_id, inverse_of: :product_fields
  has_many :category_product_fields, dependent: :delete_all
  has_many :categories, through: :category_product_fields
  # Deleting a field keeps its values: they become ordinary specifications of the same name.
  has_many :product_attributes, dependent: :nullify

  scope :ordered, -> { order(:position, :id) }

  attr_readonly :key
  # What the activity log calls it (ActivityEvent.label_for).
  alias_attribute :name, :label

  normalizes :label, with: ->(text) { text.to_s.squish }
  normalizes :unit, with: ->(text) { text.to_s.squish.presence }
  normalizes :choices, with: ->(list) { Array(list).map { |choice| choice.to_s.squish }.reject(&:empty?) }

  # Set to make a pick list's choices out of whatever values it lacks, in the same save.
  attr_accessor :add_values_as_choices

  before_validation :drop_other_kinds_settings
  before_validation :take_values_as_choices, if: :add_values_as_choices

  validates :label, presence: true, length: { maximum: ProductAttribute::KEY_MAX_LENGTH },
                    uniqueness: { scope: :org_id, case_sensitive: false }
  validates :kind, inclusion: { in: KINDS }
  validates :unit, length: { maximum: UNIT_MAX_LENGTH }
  validate :choices_are_usable, if: -> { kind == "pick_list" }
  validate :values_still_fit, on: :update, if: -> { kind_changed? || choices_changed? }
  validate :new_label_is_free, :collections_keep_their_products, on: :update, if: :label_changed?

  before_create :make_key, :place_last
  after_update :rename_values, if: :saved_change_to_label?
  after_update :respell_values, if: :saved_change_to_choices?
  after_commit :reindex_products, on: :update, if: -> { saved_change_to_label? || saved_change_to_choices? }

  # The fields a product in this category has, in the order they're shown: those for all products
  # in the store's order, then each category's from the top one down, in that category's order.
  # A field offered twice keeps its first place.
  def self.applicable_to(org_id, category)
    everywhere = where(org_id: org_id, all_products: true).ordered.to_a
    chain = category ? category.lineage : []
    assigned = CategoryProductField.where(category_id: chain.map(&:id)).includes(:product_field).order(:position, :id).group_by(&:category_id)

    (everywhere + chain.flat_map { |each| assigned.fetch(each.id, []).map(&:product_field) }).uniq
  end

  # Each value once, ignoring case, in the spelling used most; a tie goes to the one that sorts first.
  def self.merged_spellings(values)
    values.group_by(&:downcase).values.map { |same| same.tally.min_by { |spelling, count| [-count, spelling] }.first }.sort_by(&:downcase)
  end

  # The value as this field keeps it, or nil when it doesn't fit the field.
  def stored_value(value)
    text = value.to_s.squish
    case kind
    when "pick_list" then choices.find { |choice| choice.casecmp?(text) }
    when "number" then text[NUMBER_FORMAT]
    else text
    end
  end

  def requirement
    case kind
    when "pick_list" then "must be one of: #{choices.join(', ')}"
    when "number" then "must be a number, without the unit"
    end
  end

  # The values products hold that a pick list's choices lack.
  def values_missing_from_choices
    return [] unless kind == "pick_list" && persisted?

    self.class.merged_spellings(product_attributes.reject { |row| stored_value(row.value) }.map(&:value))
  end

  # Puts the field in exactly these categories of its store: new ones get it last.
  def assign_categories!(ids)
    category_product_fields.where.not(category_id: ids).delete_all
    (ids - category_product_fields.pluck(:category_id)).each do |category_id|
      last = CategoryProductField.where(category_id: category_id).maximum(:position)
      category_product_fields.create!(category_id: category_id, position: (last || -1) + 1)
    end
  end

  # update_all skips the rows' callbacks, so what reads them is brought up to date here.
  def reindex_products
    ids = product_attributes.distinct.pluck(:product_id)
    Product.refresh_search_terms(ids)
    return unless defined?(::Ai) && ::Ai.respond_to?(:enabled?) && ::Ai.enabled?

    Product.where(id: ids, status: "active").find_each { |product| GenerateProductEmbeddingJob.perform_later(product.id) }
  end

  private

  def drop_other_kinds_settings
    self.choices = [] unless kind == "pick_list"
    self.unit = nil unless kind == "number"
    self.filterable = false unless kind == "pick_list"
  end

  def choices_are_usable
    return errors.add(:choices, "need at least one value") if choices.empty?

    errors.add(:choices, "list the same value twice") if choices.map(&:downcase).uniq.size != choices.size
    errors.add(:choices, "can be at most #{ProductAttribute::VALUE_MAX_LENGTH} characters each") if choices.any? { |c| c.length > ProductAttribute::VALUE_MAX_LENGTH }
  end

  def take_values_as_choices
    self.choices = choices + values_missing_from_choices
  end

  # No value is changed behind the team's back: a change that would leave some invalid is refused.
  def values_still_fit
    misfits = product_attributes.reject { |row| stored_value(row.value) }
    return if misfits.empty?

    values = self.class.merged_spellings(misfits.map(&:value))
    holders = named_products(Product.where(id: misfits.map(&:product_id)))
    attribute = kind_changed? ? :kind : :choices
    errors.add(attribute, "can't change: #{listed(values)} wouldn't fit, on #{holders}. Change those values first")
  end

  # "Linen Shirt, Chef Knife and 3 more"
  def named_products(scope)
    listed(scope.order(:name).limit(NAMED_IN_ERRORS).pluck(:name), total: scope.count)
  end

  def listed(names, total: names.size)
    shown = names.first(NAMED_IN_ERRORS)
    shown += ["#{total - shown.size} more"] if total > shown.size
    shown.to_sentence
  end

  # A product with a value here and another specification of the new name would end up with two of
  # that name, and couldn't be saved again.
  def new_label_is_free
    return if label.casecmp?(label_was.to_s)

    others = ProductAttribute.where("lower(product_attributes.key) = ?", label.downcase)
                             .where("product_attributes.product_field_id IS DISTINCT FROM ?", id)
    clashing = Product.where(id: product_attributes.select(:product_id)).where(id: others.select(:product_id)).order(:name)
    return if clashing.empty?

    errors.add(:label, "is already a specification of #{named_products(clashing)}. Remove or rename it there first")
  end

  # Collection rules match ordinary specifications too, and follow a rename. A rule that also
  # matches one, under the old name or the new, would show different products afterwards.
  def collections_keep_their_products
    return if label.casecmp?(label_was.to_s)

    ordinary = ordinary_specifications_named([label_was.downcase, label.downcase])
    changed = rules_naming(label_was).select do |collection|
      ordinary.exists?(["lower(product_attributes.value) = ?", collection.rules["attribute_value"].to_s.strip.downcase])
    end
    return if changed.empty?

    errors.add(:label, "can't change: #{changed.map(&:name).sort.to_sentence} would show different products, because some have \"#{label_was}\" " \
                       "or \"#{label}\" as an ordinary specification. Change the collection's rule or those specifications first")
  end

  def ordinary_specifications_named(names)
    ProductAttribute.joins(:product).where(products: { org_id: org_id }, product_field_id: nil)
                    .where("lower(product_attributes.key) IN (?)", names)
  end

  # The store's collections whose rule picks by this specification name.
  def rules_naming(name)
    Collection.where(org_id: org_id).where("lower(collections.rules->>'attribute_key') = ?", name.downcase)
  end

  def counted_products(rows)
    count = rows.distinct.count(:product_id)
    "#{count} #{'product'.pluralize(count)}"
  end

  def make_key
    base = label.parameterize.presence || "field"
    taken = self.class.where(org_id: org_id).pluck(:key).to_set
    self.key = taken.include?(base) ? (2..).lazy.map { |n| "#{base}-#{n}" }.find { |candidate| taken.exclude?(candidate) } : base
  end

  def place_last
    self.position = (self.class.where(org_id: org_id).maximum(:position) || -1) + 1
  end

  # Values carry the label as their name, and so do the collection rules that pick them.
  def rename_values
    # rubocop:disable Rails/SkipsModelValidations -- one statement each, in the field's transaction
    product_attributes.update_all(key: label, updated_at: Time.current)
    rules_naming(label_before_last_save)
              .update_all(["rules = jsonb_set(rules, '{attribute_key}', to_jsonb(?::text)), updated_at = ?", label, Time.current])
    # rubocop:enable Rails/SkipsModelValidations
  end

  def respell_values
    choices.each do |choice|
      product_attributes.where("lower(product_attributes.value) = ? AND product_attributes.value <> ?", choice.downcase, choice)
                        .update_all(value: choice, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    end
  end
end
