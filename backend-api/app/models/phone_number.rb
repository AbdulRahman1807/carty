# frozen_string_literal: true

# A phone number as accounts store it and sign-in looks it up: digits only, with an Indian mobile
# number kept as its 10-digit national number however it was typed ("+91 98765 43210",
# "098765 43210"), so the same number always matches.
module PhoneNumber
  INDIAN_MOBILE = /\A[6-9]\d{9}\z/

  def self.normalize(raw)
    digits = raw.to_s.gsub(/\D/, "")
    national = digits.delete_prefix("91") if digits.length == 12
    national = digits.delete_prefix("0") if digits.length == 11
    national&.match?(INDIAN_MOBILE) ? national : digits
  end
end
