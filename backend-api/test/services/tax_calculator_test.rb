require "test_helper"

class TaxCalculatorTest < ActiveSupport::TestCase
  setup do
    TaxCalculator.reset_configuration!
  end

  teardown do
    TaxCalculator.reset_configuration!
  end

  test "calculates standard 18% tax on taxable amount" do
    result = TaxCalculator.calculate(taxable_amount: 100.0)

    assert_equal 18.0, result.tax_amount.to_f
    assert_equal 100.0, result.taxable_amount.to_f
    assert_equal 0.18, result.rate.to_f
    assert_equal "GST (18%)", result.tax_name
  end

  test "rounds tax half-up to two decimal places" do
    # 99.55 * 0.18 = 17.919 -> rounds to 17.92
    result = TaxCalculator.calculate(taxable_amount: 99.55)
    assert_equal 17.92, result.tax_amount.to_f

    # 10.25 * 0.18 = 1.845 -> rounds to 1.85
    result2 = TaxCalculator.calculate(taxable_amount: 10.25)
    assert_equal 1.85, result2.tax_amount.to_f
  end

  test "handles zero taxable amount" do
    result = TaxCalculator.calculate(taxable_amount: 0.0)
    assert_equal 0.0, result.tax_amount.to_f
  end

  test "handles negative taxable amount by clamping to zero" do
    result = TaxCalculator.calculate(taxable_amount: -50.0)
    assert_equal 0.0, result.tax_amount.to_f
    assert_equal 0.0, result.taxable_amount.to_f
  end

  test "supports custom configurable tax rate" do
    result = TaxCalculator.calculate(taxable_amount: 200.0, rate: 0.12)
    assert_equal 24.0, result.tax_amount.to_f
    assert_equal 0.12, result.rate.to_f
    assert_equal "Tax (12%)", result.tax_name
  end

  test "provides reproducible breakdown details" do
    result = TaxCalculator.calculate(taxable_amount: 150.0)
    details = result.details

    assert_equal 0.18, details[:rate]
    assert_equal 150.0, details[:taxable_amount]
    assert_equal 27.0, details[:tax_amount]
    assert_equal "ROUND_HALF_UP", details[:rounding]
    assert_equal "INR", details[:currency]
  end
end
