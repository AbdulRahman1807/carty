# Indexes for the order queries that run all the time, so they read only the rows they need as the
# store's orders grow:
# - the admin order list: a store's newest orders first;
# - ExpireUnpaidOrdersJob, every 5 minutes: pending, unpaid orders past expires_at, oldest first;
# - the best-selling product sort: paid orders of the last 90 days.
# Not partial indexes: with prepared statements (production) the status values arrive as bind
# parameters, and Postgres can't use a partial index for a plan it reuses across values.
class AddOrderListAndSweepIndexes < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :orders, %i[org_id created_at], algorithm: :concurrently
    add_index :orders, %i[status payment_status expires_at], algorithm: :concurrently
    add_index :orders, %i[payment_status created_at], algorithm: :concurrently
  end
end
