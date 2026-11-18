# frozen_string_literal: true

# The store's currency. Money in the app is BigDecimal rupees, matching the decimal(12, 2)
# columns. Razorpay, like most payment gateways, takes and reports amounts as integers in the
# currency's smallest unit (₹1,899.50 is 189950 paise). These are the only conversions between
# the two and the one way amounts are written for people, so Float never touches money.
module Inr
  module_function

  # BigDecimal/Integer/String rupees -> Integer paise, rounding half-up to the nearest paisa.
  def to_paise(rupees)
    (BigDecimal(rupees.to_s) * 100).round(0, BigDecimal::ROUND_HALF_UP).to_i
  end

  # Integer paise (or a whole-number string, as sent in a request) -> BigDecimal rupees.
  # Raises ArgumentError for anything that is not a whole number of paise.
  def from_paise(paise)
    whole = paise.is_a?(Integer) ? paise : Integer(paise.to_s, 10)
    BigDecimal(whole) / 100
  end

  # "1899.50": the amount rounded half-up to the paisa, always with two decimals.
  def decimal(amount)
    rupees, paise = BigDecimal((amount || 0).to_s).round(2, BigDecimal::ROUND_HALF_UP).to_s("F").split(".")
    "#{rupees}.#{paise.to_s.ljust(2, '0')}"
  end

  # "₹12,34,567.50": the rupee sign, Indian digit grouping (lakh, crore) and two decimals.
  def format(amount)
    sign = BigDecimal((amount || 0).to_s).round(2, BigDecimal::ROUND_HALF_UP).negative? ? "-" : ""
    rupees, paise = decimal(amount).delete_prefix("-").split(".")
    grouped = rupees.length > 3 ? "#{rupees[0...-3].reverse.scan(/\d{1,2}/).join(',').reverse},#{rupees[-3..]}" : rupees
    "#{sign}₹#{grouped}.#{paise}"
  end

  # True for a non-negative amount given in whole paise (at most two decimals), as a store
  # setting such as the shipping rate must be. Accepts numbers or numeric strings.
  def valid_amount?(value)
    amount = BigDecimal(value.to_s, exception: false)
    !amount.nil? && amount >= 0 && amount.round(2) == amount
  end
end
