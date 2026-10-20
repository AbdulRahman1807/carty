# frozen_string_literal: true

class AddStorefrontAndBusinessSettingsToOrganizations < ActiveRecord::Migration[8.0]
  def change
    add_column :organizations, :storefront_config, :jsonb, default: {}, null: false
    add_column :organizations, :business_settings, :jsonb, default: {}, null: false

    add_index :organizations, :storefront_config, using: :gin
    add_index :organizations, :business_settings, using: :gin
  end
end
