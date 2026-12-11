# When the customer's checkout reported a payment the bank hadn't captured yet (verify answered
# "processing"). While such a payment is pending, the order says so and no second payment is
# started for it (Payment#awaiting_capture?).
class AddAwaitingCaptureSinceToPayments < ActiveRecord::Migration[8.1]
  def change
    add_column :payments, :awaiting_capture_since, :datetime
  end
end
