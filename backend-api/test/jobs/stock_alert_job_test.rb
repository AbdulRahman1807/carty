# frozen_string_literal: true

require "test_helper"

# Emails a customer once when the size they asked about can be bought again, however stock came back.
class StockAlertJobTest < ActiveJob::TestCase
  setup do
    @user = users(:customer)
    @product = products(:tshirt)
    @variant = @product.variants.create!(name: "Sold out", sku: "TEE-SO", price: 29.99, stock: 0)
    @alert = @user.stock_alerts.create!(product: @product, product_variant: @variant)
    ActionMailer::Base.deliveries.clear
  end

  def run_job
    perform_enqueued_jobs { StockAlertJob.perform_now }
  end

  test "nothing is sent while the size is sold out" do
    run_job

    assert_empty ActionMailer::Base.deliveries
    assert_nil @alert.reload.notified_at
  end

  test "one email when it is back, however the stock came back, and never a second" do
    @variant.update_columns(stock: 4) # a raw write: no callback runs, the job still finds it

    run_job
    run_job

    mail = ActionMailer::Base.deliveries.sole
    assert_equal [@user.email_address], mail.to
    assert_match "Back in stock: Classic Tee", mail.subject
    assert_includes mail.text_part.body.to_s, "/products/classic-tee"
    assert_not_nil @alert.reload.notified_at

    # Asking again after being told opens a new alert, and gets a new email once it's back.
    @variant.update_columns(stock: 0)
    again = @user.stock_alerts.create!(product: @product, product_variant: @variant)
    @variant.update_columns(stock: 1)
    run_job
    assert_equal 2, ActionMailer::Base.deliveries.size
    assert_not_nil again.reload.notified_at
  end

  test "a size that is switched off, or a product that is off sale, isn't announced" do
    @variant.update_columns(stock: 3, is_active: false)
    run_job
    assert_empty ActionMailer::Base.deliveries

    @variant.update_columns(is_active: true)
    @product.update_columns(status: "archived")
    run_job
    assert_empty ActionMailer::Base.deliveries
    assert_nil @alert.reload.notified_at, "still waiting for the product to come back"
  end

  test "deleting the account removes its alerts" do
    @user.anonymize_account!
    assert_empty StockAlert.where(user_id: @user.id)
  end
end
