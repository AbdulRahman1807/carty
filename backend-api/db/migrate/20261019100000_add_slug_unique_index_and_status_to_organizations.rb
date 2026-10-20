# frozen_string_literal: true

class AddSlugUniqueIndexAndStatusToOrganizations < ActiveRecord::Migration[8.0]
  def change
    add_column :organizations, :status, :string, default: "published", null: false
    add_index :organizations, :status
    add_index :organizations, :slug, unique: true
  end
end
