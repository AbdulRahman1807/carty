class CreateCreditNotesAndDuplicatePaymentFlag < ActiveRecord::Migration[8.0]
  def change
    # GST credit notes (CGST Act s.34): issued when a refund reduces the value of an invoiced supply.
    create_table :credit_notes do |t|
      t.bigint :org_id, null: false
      t.references :order, null: false, foreign_key: true
      t.references :payment, null: false, foreign_key: true
      t.references :refund_operation, null: false, foreign_key: true, index: { unique: true }
      t.string :credit_note_number, null: false
      t.string :fiscal_year, null: false
      t.datetime :issued_at, null: false
      t.string :original_invoice_number, null: false
      t.datetime :original_invoiced_at
      t.decimal :amount, precision: 12, scale: 2, null: false
      t.decimal :taxable_value, precision: 12, scale: 2, null: false
      t.decimal :tax_amount, precision: 12, scale: 2, null: false
      t.decimal :cgst, precision: 12, scale: 2, null: false, default: 0
      t.decimal :sgst, precision: 12, scale: 2, null: false, default: 0
      t.decimal :igst, precision: 12, scale: 2, null: false, default: 0
      t.string :supply_type
      t.string :place_of_supply
      t.jsonb :lines, null: false, default: []
      t.string :reason
      t.timestamps
    end
    add_index :credit_notes, [:org_id, :credit_note_number], unique: true
    add_foreign_key :credit_notes, :organizations, column: :org_id
    add_check_constraint :credit_notes, "amount > 0 AND taxable_value >= 0 AND tax_amount >= 0", name: "check_credit_notes_amounts"

    # A second successful payment for an order that was already paid. It is not part of the
    # invoiced supply: it must be refunded, and its refund must not issue a credit note.
    add_column :payments, :duplicate_of_payment_id, :bigint
    add_index :payments, :duplicate_of_payment_id
    add_foreign_key :payments, :payments, column: :duplicate_of_payment_id
  end
end
