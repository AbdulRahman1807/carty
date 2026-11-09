# Razorpay credentials are deployment configuration (environment variables), no longer
# stored in the database or editable from the admin panel.
class DropMerchantPaymentConfigs < ActiveRecord::Migration[8.0]
  def up
    drop_table :merchant_payment_configs
  end

  def down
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
    add_index :merchant_payment_configs, [:org_id, :provider, :version], unique: true, name: "index_merchant_payment_configs_version_unique"
    add_index :merchant_payment_configs, [:org_id, :provider], unique: true, where: "(is_active = true)", name: "index_merchant_payment_configs_active_unique"
    add_foreign_key :merchant_payment_configs, :organizations, column: :org_id, on_delete: :cascade
  end
end
