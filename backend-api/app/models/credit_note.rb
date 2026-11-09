# GST credit note issued against a tax invoice when a refund reduces the value of the supply
# (CGST Act s.34). Immutable once issued; corrections are made by issuing further documents.
class CreditNote < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id
  belongs_to :order
  belongs_to :payment
  belongs_to :refund_operation

  validates :credit_note_number, :fiscal_year, :issued_at, :original_invoice_number, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validates :taxable_value, :tax_amount, :cgst, :sgst, :igst, numericality: { greater_than_or_equal_to: 0 }

  before_update { raise ActiveRecord::ReadOnlyRecord, "Credit notes are immutable once issued" }
  before_destroy { throw :abort }
end
