# frozen_string_literal: true

class CreateMerchantPaymentConfigs < ActiveRecord::Migration[8.0]
  def change
    create_table :merchant_payment_configs do |t|
      t.bigint :org_id, null: false
      t.string :provider, default: "razorpay", null: false
      t.string :key_id, null: false
      t.text :key_secret, null: false
      t.text :webhook_secret, null: false
      t.boolean :is_active, default: true, null: false
      t.string :environment, default: "production", null: false
      t.integer :version, default: 1, null: false
      t.datetime :archived_at
      t.datetime :revoked_at

      t.timestamps
    end

    add_foreign_key :merchant_payment_configs, :organizations, column: :org_id, on_delete: :cascade

    # Fast tenant lookups
    add_index :merchant_payment_configs, :org_id

    # Enforce exactly one ACTIVE configuration per store and payment provider
    add_index :merchant_payment_configs, [:org_id, :provider],
              unique: true,
              name: "index_merchant_payment_configs_active_unique",
              where: "is_active = true"

    # Enforce unique version numbers per store and provider for historical tracking & audit
    add_index :merchant_payment_configs, [:org_id, :provider, :version],
              unique: true,
              name: "index_merchant_payment_configs_version_unique"
  end
end
