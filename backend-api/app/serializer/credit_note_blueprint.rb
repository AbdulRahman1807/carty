class CreditNoteBlueprint < Blueprinter::Base
  identifier :id

  fields :credit_note_number, :fiscal_year, :issued_at, :original_invoice_number, :original_invoiced_at,
         :amount, :taxable_value, :tax_amount, :cgst, :sgst, :igst, :supply_type, :place_of_supply,
         :lines, :reason, :refund_operation_id, :payment_id
end
