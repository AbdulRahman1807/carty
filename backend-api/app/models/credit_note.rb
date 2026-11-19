# GST credit note issued against a tax invoice when a refund reduces the value of the supply,
# or when a cash-on-delivery order comes back undelivered (CGST Act s.34). Immutable once
# issued; corrections are made by issuing further documents. A refund's note names its payment
# and refund; an undelivered order's note has neither (CreditNoteIssuer).
class CreditNote < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id, inverse_of: false
  belongs_to :order
  belongs_to :payment, optional: true
  belongs_to :refund_operation, optional: true

  validates :credit_note_number, :fiscal_year, :issued_at, :original_invoice_number, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validates :taxable_value, :tax_amount, :cgst, :sgst, :igst, numericality: { greater_than_or_equal_to: 0 }

  before_update { raise ActiveRecord::ReadOnlyRecord, "Credit notes are immutable once issued" }
  before_destroy { throw :abort }
end
