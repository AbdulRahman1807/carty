# Gapless, per-store, per-document-type, per-financial-year counter for GST documents
# (tax invoices and credit notes each have their own series).
# GST rules: numbers must be consecutive, unique within a financial year (April–March), and
# at most 16 characters (letters, digits, "-" and "/").
class InvoiceSequence < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id, inverse_of: false

  DOCUMENT_TYPES = {
    "invoice" => { setting: "invoice_prefix", default_prefix: "INV" },
    "credit_note" => { setting: "credit_note_prefix", default_prefix: "CN" },
  }.freeze
  DEFAULT_PREFIX = DOCUMENT_TYPES["invoice"][:default_prefix]
  MAX_LENGTH = 16

  validates :document_type, inclusion: { in: DOCUMENT_TYPES.keys }

  # Must be called inside the transaction that issues the document, so a rollback also rolls
  # back the counter (keeping the series gapless). Concurrent callers serialize on the row lock.
  def self.next_number!(organization, at: Time.current, document_type: "invoice")
    raise ArgumentError, "unknown document type #{document_type}" unless DOCUMENT_TYPES.key?(document_type)

    fy = fiscal_year_for(at)
    scope = where(org_id: organization.id, document_type: document_type, fiscal_year: fy)
    seq = scope.lock.first
    unless seq
      begin
        transaction(requires_new: true) { create!(org_id: organization.id, document_type: document_type, fiscal_year: fy) }
      rescue ActiveRecord::RecordNotUnique
        # created concurrently; fall through to the locked read
      end
      seq = scope.lock.first!
    end

    seq.increment!(:last_number) # rubocop:disable Rails/SkipsModelValidations -- atomic counter under the row lock
    format_number(prefix_for(organization, document_type), fy, seq.last_number)
  end

  # "2026-27" for any date from 1 Apr 2026 to 31 Mar 2027 (IST).
  def self.fiscal_year_for(time)
    t = time.in_time_zone("Asia/Kolkata")
    start_year = t.month >= 4 ? t.year : t.year - 1
    "#{start_year}-#{(start_year + 1).to_s[-2..]}"
  end

  def self.prefix_for(organization, document_type = "invoice")
    config = DOCUMENT_TYPES.fetch(document_type)
    raw = organization.business_settings.is_a?(Hash) ? organization.business_settings[config[:setting]] : nil
    prefix = raw.to_s.upcase.gsub(/[^A-Z0-9]/, "").first(4)
    prefix.presence || config[:default_prefix]
  end

  # e.g. "INV/26-27/000123" (16 chars)
  def self.format_number(prefix, fiscal_year, number)
    short_fy = "#{fiscal_year[2, 2]}-#{fiscal_year[-2..]}"
    head = "#{prefix}/#{short_fy}/"
    digits = [MAX_LENGTH - head.length, number.to_s.length].max
    "#{head}#{number.to_s.rjust(digits, '0')}"
  end
end
