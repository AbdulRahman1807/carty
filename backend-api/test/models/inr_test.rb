require "test_helper"

# The one place rupees become gateway paise (and back) and are written for people.
class InrTest < ActiveSupport::TestCase
  test "rupees become whole paise, rounding half-up to the paisa" do
    assert_equal 189_950, Inr.to_paise(BigDecimal("1899.5"))
    assert_equal 189_950, Inr.to_paise("1899.50")
    assert_equal 100, Inr.to_paise(1)
    assert_equal 101, Inr.to_paise("1.005")
    assert_equal 100, Inr.to_paise("1.004")
    assert_kind_of Integer, Inr.to_paise("12.34")
  end

  test "paise become exact BigDecimal rupees, and only whole paise are accepted" do
    assert_equal BigDecimal("1899.5"), Inr.from_paise(189_950)
    assert_equal BigDecimal("0.05"), Inr.from_paise("5")
    assert_kind_of BigDecimal, Inr.from_paise(1)
    assert_raises(ArgumentError) { Inr.from_paise("12.5") }
    assert_raises(ArgumentError) { Inr.from_paise("abc") }
    assert_raises(ArgumentError) { Inr.from_paise("") }
  end

  test "amounts are written with the rupee sign, Indian grouping and two decimals" do
    assert_equal "₹12,34,567.50", Inr.format(BigDecimal("1234567.5"))
    assert_equal "₹999.00", Inr.format(999)
    assert_equal "₹0.00", Inr.format(nil)
    assert_equal "-₹0.50", Inr.format("-0.5")
    assert_equal "1899.50", Inr.decimal("1899.5")
    assert_equal "0.05", Inr.decimal("0.049")
  end

  test "a store amount setting must be a non-negative amount in whole paise" do
    assert Inr.valid_amount?(50)
    assert Inr.valid_amount?("49.99")
    assert Inr.valid_amount?(0)
    assert_not Inr.valid_amount?("12.345")
    assert_not Inr.valid_amount?("-1")
    assert_not Inr.valid_amount?("abc")
    assert_not Inr.valid_amount?(nil)
  end
end
