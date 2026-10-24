class AddGuestTokenDigestToOrders < ActiveRecord::Migration[8.0]
  def change
    add_column :orders, :guest_token_digest, :string
    add_index :orders, :guest_token_digest
  end
end
