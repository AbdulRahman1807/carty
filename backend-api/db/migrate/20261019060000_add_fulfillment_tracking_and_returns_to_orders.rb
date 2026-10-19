# db/migrate/20261019060000_add_fulfillment_tracking_and_returns_to_orders.rb
# frozen_string_literal: true

class AddFulfillmentTrackingAndReturnsToOrders < ActiveRecord::Migration[8.0]
  def change
    # 1. Fulfillment and tracking fields on orders
    change_table :orders, bulk: true do |t|
      t.string   :carrier_name
      t.string   :tracking_number
      t.string   :tracking_url
      t.datetime :shipped_at
      t.datetime :delivered_at
      t.datetime :cancelled_at
      t.string   :cancellation_reason
    end

    add_index :orders, [:org_id, :status], name: "index_orders_on_org_id_and_status"
    add_index :orders, [:user_id, :status], name: "index_orders_on_user_id_and_status"
    add_index :orders, :tracking_number, name: "index_orders_on_tracking_number"

    # 2. Immutable fulfillment and lifecycle audit event history
    create_table :order_fulfillment_events do |t|
      t.references :order, null: false, foreign_key: true
      t.references :org, null: false, foreign_key: { to_table: :organizations }
      t.references :user, null: true, foreign_key: true # actor (admin, customer, or nil for system/gateway)
      t.string     :event_type, null: false
      t.string     :from_status
      t.string     :to_status, null: false
      t.text       :notes
      t.jsonb      :metadata, default: {}, null: false

      t.timestamps
    end

    add_index :order_fulfillment_events, [:order_id, :created_at], name: "index_order_fulfillment_events_on_order_id_and_created_at"
    add_index :order_fulfillment_events, [:org_id, :event_type], name: "index_order_fulfillment_events_on_org_id_and_event_type"

    # 3. Customer returns workflow tables
    create_table :order_returns do |t|
      t.references :order, null: false, foreign_key: true
      t.references :org, null: false, foreign_key: { to_table: :organizations }
      t.references :user, null: false, foreign_key: true # customer requesting return
      t.string     :status, default: "requested", null: false
      t.string     :reason, null: false
      t.text       :admin_notes
      t.decimal    :refund_amount, precision: 12, scale: 2, default: "0.0", null: false
      t.datetime   :requested_at, null: false
      t.datetime   :actioned_at
      t.references :actioned_by, null: true, foreign_key: { to_table: :users }
      t.datetime   :received_at
      t.references :received_by, null: true, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :order_returns, [:order_id, :status], name: "index_order_returns_on_order_id_and_status"
    add_index :order_returns, [:org_id, :status], name: "index_order_returns_on_org_id_and_status"
    add_index :order_returns, [:user_id, :status], name: "index_order_returns_on_user_id_and_status"

    # 4. Item-level return tracking supporting partial returns
    create_table :order_return_items do |t|
      t.references :order_return, null: false, foreign_key: true
      t.references :order_item, null: false, foreign_key: true
      t.integer    :quantity, default: 1, null: false
      t.string     :reason

      t.timestamps
    end

    add_index :order_return_items, [:order_return_id, :order_item_id], unique: true, name: "index_return_items_unique_per_return"
  end
end
