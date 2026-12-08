# frozen_string_literal: true

# The seller as printed on a GST tax invoice (TaxInvoicePdf, GstDocumentPdf): the store's legal
# name, address, GSTIN, registration state and support contact. Order saves this when it issues
# the invoice, so an issued invoice keeps the details it was issued with.
module InvoiceSeller
  def self.details_for(store)
    config = store.effective_storefront_config
    legal = config["legal"].is_a?(Hash) ? config["legal"] : {}
    state = GstCalculator.seller_state(store)

    {
      "legal_name" => legal["legal_entity_name"].presence || store.name,
      "store_name" => config["store_name"].presence || store.name,
      "address" => legal["registered_address"].presence,
      "gstin" => gstin(store),
      "state" => state,
      "state_code" => GstCalculator.state_code(state),
      "gst_exempt" => GstCalculator.gst_exempt?(store),
      "email" => store.support_email,
      "phone" => legal["customer_support_phone"].presence,
    }
  end

  # The store's GSTIN, left off when it is the example one outside development and test.
  def self.gstin(store)
    gstin = GstCalculator.gstin(store).presence
    gstin unless gstin && GstCalculator.demo_gstin?(gstin) && !GstCalculator.demo_gstin_allowed?
  end
  private_class_method :gstin
end
