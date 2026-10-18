class CreateAddressesAndAddAccountFieldsToUsers < ActiveRecord::Migration[8.0]
  def change
    # 1. Saved Addresses table
    create_table :addresses do |t|
      t.references :org, null: false, foreign_key: { to_table: :organizations }
      t.references :user, null: false, foreign_key: true
      t.string :full_name, null: false
      t.string :phone_number, null: false
      t.string :address_line_1, null: false
      t.string :address_line_2
      t.string :city, null: false
      t.string :state, null: false
      t.string :postal_code, null: false
      t.string :country, default: "IN", null: false
      t.boolean :is_default, default: false, null: false
      t.string :address_type, default: "shipping", null: false

      t.timestamps
    end

    add_index :addresses, [:user_id, :is_default]
    add_index :addresses, [:org_id, :user_id]
    add_index :addresses, [:user_id, :address_type],
              unique: true,
              where: "is_default = true",
              name: "index_unique_default_address_per_user_and_type"

    # 2. Account management fields on users
    add_column :users, :email_verified_at, :datetime
    add_column :users, :email_verification_token_digest, :string
    add_column :users, :email_verification_sent_at, :datetime
    add_column :users, :password_changed_at, :datetime
    add_column :users, :deleted_at, :datetime

    add_index :users, :email_verification_token_digest
    add_index :users, :deleted_at
  end
end
