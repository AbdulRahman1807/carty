# frozen_string_literal: true

# What a product's variants are chosen by, e.g. ["Colour", "Size"], so the product page can show a
# row of colours and a row of sizes instead of one long list. A variant keeps one name in the
# same order ("Black / M"); the values are read from it.
class AddOptionNamesToProducts < ActiveRecord::Migration[8.0]
  def change
    add_column :products, :option_names, :string, array: true, default: [], null: false
  end
end
