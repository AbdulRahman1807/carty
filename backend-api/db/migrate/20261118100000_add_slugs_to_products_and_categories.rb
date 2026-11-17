# Readable URLs for products and categories (/products/linen-shirt, /categories/shirts), unique
# within a store, plus friendly_id's history table so an old slug keeps redirecting to the new
# one if a slug is ever changed. Existing rows get slugs from their names.
class AddSlugsToProductsAndCategories < ActiveRecord::Migration[8.0]
  class MigrationProduct < ActiveRecord::Base
    self.table_name = "products"
  end

  class MigrationCategory < ActiveRecord::Base
    self.table_name = "categories"
  end

  class MigrationSlug < ActiveRecord::Base
    self.table_name = "friendly_id_slugs"
  end

  def up
    create_table :friendly_id_slugs do |t|
      t.string :slug, null: false
      t.integer :sluggable_id, null: false
      t.string :sluggable_type, limit: 50
      t.string :scope
      t.datetime :created_at
    end
    add_index :friendly_id_slugs, [:sluggable_type, :sluggable_id]
    add_index :friendly_id_slugs, [:slug, :sluggable_type], length: { slug: 140, sluggable_type: 50 }
    add_index :friendly_id_slugs, [:slug, :sluggable_type, :scope], length: { slug: 70, sluggable_type: 50, scope: 70 }, unique: true

    add_column :products, :slug, :string
    add_column :categories, :slug, :string
    backfill(MigrationProduct, "Product", "product")
    backfill(MigrationCategory, "Category", "category")

    change_column_null :products, :slug, false
    change_column_null :categories, :slug, false
    add_index :products, [:org_id, :slug], unique: true
    add_index :categories, [:org_id, :slug], unique: true
  end

  def down
    remove_index :categories, [:org_id, :slug]
    remove_index :products, [:org_id, :slug]
    remove_column :categories, :slug
    remove_column :products, :slug
    drop_table :friendly_id_slugs
  end

  private

  # The same rule friendly_id applies to new records: the name, parameterized, with -2, -3…
  # added when a store already has that slug. Each slug is also recorded in the history table,
  # as friendly_id does on save, so it keeps working if the slug is ever changed.
  def backfill(model, sluggable_type, fallback)
    taken = Hash.new { |hash, key| hash[key] = Set.new }
    model.order(:id).find_each do |record|
      base = record.name.to_s.parameterize.presence || fallback
      slug = base
      suffix = 2
      while taken[record.org_id].include?(slug)
        slug = "#{base}-#{suffix}"
        suffix += 1
      end
      taken[record.org_id] << slug
      record.update_columns(slug: slug) # rubocop:disable Rails/SkipsModelValidations -- bare migration model, no validations to run
      MigrationSlug.create!(slug: slug, sluggable_id: record.id, sluggable_type: sluggable_type,
                            scope: "org_id:#{record.org_id}", created_at: Time.current)
    end
  end
end
