# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_14_100200) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "fuzzystrmatch"
  enable_extension "pg_catalog.plpgsql"
  enable_extension "pg_trgm"
  enable_extension "vector"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "activity_events", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.bigint "actor_id"
    t.string "actor_name"
    t.string "actor_email"
    t.string "actor_role"
    t.string "action", null: false
    t.string "subject_type"
    t.bigint "subject_id"
    t.string "subject_label"
    t.jsonb "changes_made", default: {}, null: false
    t.jsonb "metadata", default: {}, null: false
    t.string "ip_address"
    t.string "request_id"
    t.datetime "created_at", null: false
    t.index ["actor_id"], name: "index_activity_events_on_actor_id"
    t.index ["org_id", "action", "created_at"], name: "index_activity_events_on_org_id_and_action_and_created_at"
    t.index ["org_id", "created_at"], name: "index_activity_events_on_org_id_and_created_at"
    t.index ["subject_type", "subject_id"], name: "index_activity_events_on_subject_type_and_subject_id"
  end

  create_table "addresses", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.bigint "user_id", null: false
    t.string "full_name", null: false
    t.string "phone_number", null: false
    t.string "address_line_1", null: false
    t.string "address_line_2"
    t.string "city", null: false
    t.string "state"
    t.string "postal_code"
    t.string "country", default: "IN", null: false
    t.boolean "is_default", default: false, null: false
    t.string "address_type", default: "shipping", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id", "user_id"], name: "index_addresses_on_org_id_and_user_id"
    t.index ["org_id"], name: "index_addresses_on_org_id"
    t.index ["user_id", "address_type"], name: "index_unique_default_address_per_user_and_type", unique: true, where: "(is_default = true)"
    t.index ["user_id", "is_default"], name: "index_addresses_on_user_id_and_is_default"
    t.index ["user_id"], name: "index_addresses_on_user_id"
  end

  create_table "announcements", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.string "message", null: false
    t.string "link_label"
    t.string "link_url"
    t.datetime "starts_at"
    t.datetime "ends_at"
    t.boolean "is_active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id", "starts_at"], name: "index_announcements_on_org_id_and_starts_at"
  end

  create_table "audit_rate_limits", force: :cascade do |t|
    t.datetime "bucket_hour", null: false
    t.integer "requests_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["bucket_hour"], name: "index_audit_rate_limits_on_bucket_hour", unique: true
  end

  create_table "banners", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.string "title", null: false
    t.string "subtitle"
    t.string "button_label"
    t.string "link_url"
    t.integer "position", default: 0, null: false
    t.datetime "starts_at"
    t.datetime "ends_at"
    t.boolean "is_active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id", "position"], name: "index_banners_on_org_id_and_position"
  end

  create_table "cart_items", force: :cascade do |t|
    t.bigint "cart_id", null: false
    t.bigint "product_id", null: false
    t.bigint "product_variant_id", null: false
    t.decimal "price", precision: 10, scale: 2, null: false
    t.integer "quantity", default: 1, null: false
    t.decimal "total", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cart_id", "product_variant_id"], name: "index_cart_items_on_cart_id_and_product_variant_id", unique: true
    t.index ["cart_id"], name: "index_cart_items_on_cart_id"
    t.index ["product_id"], name: "index_cart_items_on_product_id"
    t.index ["product_variant_id"], name: "index_cart_items_on_product_variant_id"
    t.check_constraint "price >= 0::numeric", name: "check_cart_items_price_non_negative"
    t.check_constraint "quantity > 0", name: "check_cart_items_quantity_positive"
    t.check_constraint "total >= 0::numeric", name: "check_cart_items_total_non_negative"
  end

  create_table "cart_migrations", force: :cascade do |t|
    t.bigint "cart_id", null: false
    t.bigint "user_id", null: false
    t.bigint "org_id", null: false
    t.string "migration_id", null: false
    t.string "status", default: "completed", null: false
    t.jsonb "source_items", default: []
    t.jsonb "merged_items", default: []
    t.jsonb "rejected_items", default: []
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cart_id", "created_at"], name: "index_cart_migrations_on_cart_id_and_created_at"
    t.index ["cart_id"], name: "index_cart_migrations_on_cart_id"
    t.index ["migration_id"], name: "index_cart_migrations_on_migration_id", unique: true
    t.index ["org_id"], name: "index_cart_migrations_on_org_id"
    t.index ["user_id", "created_at"], name: "index_cart_migrations_on_user_id_and_created_at"
    t.index ["user_id"], name: "index_cart_migrations_on_user_id"
  end

  create_table "carts", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id"], name: "index_carts_on_org_id"
    t.index ["user_id", "org_id"], name: "index_carts_on_user_id_and_org_id", unique: true
    t.index ["user_id"], name: "index_carts_on_user_id"
  end

  create_table "catalog_words", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.text "word", null: false
    t.integer "nentry", null: false
    t.index ["org_id", "word"], name: "index_catalog_words_on_org_id_and_word", unique: true
    t.index ["word"], name: "index_catalog_words_on_word", opclass: :gin_trgm_ops, using: :gin
  end

  create_table "categories", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.string "name", null: false
    t.bigint "parent_id"
    t.boolean "is_active", default: true
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "slug", null: false
    t.integer "products_count", default: 0, null: false
    t.index ["org_id", "parent_id", "position"], name: "index_categories_on_org_id_and_parent_id_and_position"
    t.index ["org_id", "slug"], name: "index_categories_on_org_id_and_slug", unique: true
    t.index ["org_id"], name: "index_categories_on_org_id"
    t.index ["parent_id"], name: "index_categories_on_parent_id"
  end

  create_table "category_product_fields", force: :cascade do |t|
    t.bigint "category_id", null: false
    t.bigint "product_field_id", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["category_id", "product_field_id"], name: "idx_on_category_id_product_field_id_302e3a56c6", unique: true
    t.index ["product_field_id"], name: "index_category_product_fields_on_product_field_id"
  end

  create_table "collection_products", force: :cascade do |t|
    t.bigint "collection_id", null: false
    t.bigint "product_id", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["collection_id", "position"], name: "index_collection_products_on_collection_id_and_position"
    t.index ["collection_id", "product_id"], name: "index_collection_products_on_collection_id_and_product_id", unique: true
    t.index ["collection_id"], name: "index_collection_products_on_collection_id"
    t.index ["product_id"], name: "index_collection_products_on_product_id"
  end

  create_table "collections", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.string "name", null: false
    t.string "slug", null: false
    t.text "description"
    t.string "kind", default: "manual", null: false
    t.jsonb "rules", default: {}, null: false
    t.string "sort_order", default: "manual", null: false
    t.boolean "is_active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id", "slug"], name: "index_collections_on_org_id_and_slug", unique: true
    t.check_constraint "kind::text = ANY (ARRAY['manual'::character varying::text, 'automatic'::character varying::text])", name: "collections_kind_check"
  end

  create_table "coupon_redemptions", force: :cascade do |t|
    t.bigint "coupon_id", null: false
    t.bigint "order_id", null: false
    t.bigint "user_id", null: false
    t.decimal "discount_amount", precision: 12, scale: 2, null: false
    t.string "status", default: "reserved", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["coupon_id", "status"], name: "index_coupon_redemptions_on_coupon_id_and_status"
    t.index ["coupon_id", "user_id", "status"], name: "index_coupon_redemptions_on_coupon_id_and_user_id_and_status"
    t.index ["order_id"], name: "index_coupon_redemptions_on_order_id", unique: true
    t.index ["user_id"], name: "index_coupon_redemptions_on_user_id"
  end

  create_table "coupons", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.string "code", null: false
    t.string "description"
    t.string "discount_type", null: false
    t.decimal "discount_value", precision: 10, scale: 2, null: false
    t.decimal "min_subtotal", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "max_discount", precision: 12, scale: 2
    t.datetime "starts_at"
    t.datetime "expires_at"
    t.integer "max_redemptions"
    t.integer "max_redemptions_per_user", default: 1, null: false
    t.integer "redemptions_count", default: 0, null: false
    t.boolean "is_active", default: true, null: false
    t.bigint "category_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["category_id"], name: "index_coupons_on_category_id"
    t.index ["is_active", "starts_at", "expires_at"], name: "index_coupons_on_is_active_and_starts_at_and_expires_at"
    t.index ["org_id", "code"], name: "index_coupons_on_org_id_and_code", unique: true
    t.index ["org_id"], name: "index_coupons_on_org_id"
  end

  create_table "credit_notes", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.bigint "order_id", null: false
    t.bigint "payment_id"
    t.bigint "refund_operation_id"
    t.string "credit_note_number", null: false
    t.string "fiscal_year", null: false
    t.datetime "issued_at", null: false
    t.string "original_invoice_number", null: false
    t.datetime "original_invoiced_at"
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.decimal "taxable_value", precision: 12, scale: 2, null: false
    t.decimal "tax_amount", precision: 12, scale: 2, null: false
    t.decimal "cgst", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "sgst", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "igst", precision: 12, scale: 2, default: "0.0", null: false
    t.string "supply_type"
    t.string "place_of_supply"
    t.jsonb "lines", default: [], null: false
    t.string "reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["order_id"], name: "index_credit_notes_on_order_id"
    t.index ["org_id", "credit_note_number"], name: "index_credit_notes_on_org_id_and_credit_note_number", unique: true
    t.index ["payment_id"], name: "index_credit_notes_on_payment_id"
    t.index ["refund_operation_id"], name: "index_credit_notes_on_refund_operation_id", unique: true
    t.check_constraint "(payment_id IS NULL) = (refund_operation_id IS NULL)", name: "check_credit_notes_refund_has_payment"
    t.check_constraint "amount > 0::numeric AND taxable_value >= 0::numeric AND tax_amount >= 0::numeric", name: "check_credit_notes_amounts"
  end

  create_table "friendly_id_slugs", force: :cascade do |t|
    t.string "slug", null: false
    t.integer "sluggable_id", null: false
    t.string "sluggable_type", limit: 50
    t.string "scope"
    t.datetime "created_at"
    t.index ["slug", "sluggable_type", "scope"], name: "index_friendly_id_slugs_on_slug_and_sluggable_type_and_scope", unique: true
    t.index ["slug", "sluggable_type"], name: "index_friendly_id_slugs_on_slug_and_sluggable_type"
    t.index ["sluggable_type", "sluggable_id"], name: "index_friendly_id_slugs_on_sluggable_type_and_sluggable_id"
  end

  create_table "homepage_sections", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.string "kind", null: false
    t.string "title"
    t.string "subtitle"
    t.jsonb "settings", default: {}, null: false
    t.integer "position", default: 0, null: false
    t.boolean "is_active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id", "position"], name: "index_homepage_sections_on_org_id_and_position"
  end

  create_table "invoice_sequences", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.string "document_type", default: "invoice", null: false
    t.string "fiscal_year", null: false
    t.integer "last_number", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id", "document_type", "fiscal_year"], name: "index_invoice_sequences_unique_series", unique: true
  end

  create_table "notification_deliveries", force: :cascade do |t|
    t.string "notification_type", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.string "recipient", null: false
    t.string "status", default: "pending", null: false
    t.jsonb "metadata", default: {}
    t.datetime "delivered_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "attempts_count", default: 0, null: false
    t.datetime "last_attempted_at"
    t.text "last_error"
    t.string "dedupe_key", default: "", null: false
    t.index ["notification_type", "record_type", "record_id", "dedupe_key"], name: "index_notification_deliveries_unique", unique: true
    t.index ["recipient"], name: "index_notification_deliveries_on_recipient"
    t.index ["record_type", "record_id"], name: "index_notification_deliveries_on_record_type_and_record_id"
    t.index ["status", "last_attempted_at"], name: "index_notification_deliveries_status_and_attempted"
  end

  create_table "order_fulfillment_events", force: :cascade do |t|
    t.bigint "order_id", null: false
    t.bigint "org_id", null: false
    t.bigint "user_id"
    t.string "event_type", null: false
    t.string "from_status"
    t.string "to_status", null: false
    t.text "notes"
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["order_id", "created_at"], name: "index_order_fulfillment_events_on_order_id_and_created_at"
    t.index ["order_id"], name: "index_order_fulfillment_events_on_order_id"
    t.index ["org_id", "event_type"], name: "index_order_fulfillment_events_on_org_id_and_event_type"
    t.index ["org_id"], name: "index_order_fulfillment_events_on_org_id"
    t.index ["user_id"], name: "index_order_fulfillment_events_on_user_id"
  end

  create_table "order_items", force: :cascade do |t|
    t.bigint "order_id", null: false
    t.bigint "product_id", null: false
    t.bigint "product_variant_id"
    t.string "product_name"
    t.decimal "price", precision: 10, scale: 2, null: false
    t.integer "quantity", default: 1, null: false
    t.decimal "total", precision: 12, scale: 2, default: "0.0"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "gst_rate", precision: 6, scale: 4
    t.string "hsn_code"
    t.index ["order_id", "product_id"], name: "index_order_items_on_order_id_and_product_id"
    t.index ["product_id"], name: "index_order_items_on_product_id"
    t.index ["product_variant_id"], name: "index_order_items_on_product_variant_id"
    t.check_constraint "price >= 0::numeric", name: "check_order_items_price_non_negative"
    t.check_constraint "quantity > 0", name: "check_order_items_quantity_positive"
    t.check_constraint "total >= 0::numeric", name: "check_order_items_total_non_negative"
  end

  create_table "order_return_items", force: :cascade do |t|
    t.bigint "order_return_id", null: false
    t.bigint "order_item_id", null: false
    t.integer "quantity", default: 1, null: false
    t.string "reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["order_item_id"], name: "index_order_return_items_on_order_item_id"
    t.index ["order_return_id", "order_item_id"], name: "index_return_items_unique_per_return", unique: true
    t.index ["order_return_id"], name: "index_order_return_items_on_order_return_id"
  end

  create_table "order_returns", force: :cascade do |t|
    t.bigint "order_id", null: false
    t.bigint "org_id", null: false
    t.bigint "user_id", null: false
    t.string "status", default: "requested", null: false
    t.string "reason", null: false
    t.text "admin_notes"
    t.decimal "refund_amount", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "requested_at", null: false
    t.datetime "actioned_at"
    t.bigint "actioned_by_id"
    t.datetime "received_at"
    t.bigint "received_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "customer_note"
    t.index ["actioned_by_id"], name: "index_order_returns_on_actioned_by_id"
    t.index ["order_id", "status"], name: "index_order_returns_on_order_id_and_status"
    t.index ["order_id"], name: "index_order_returns_on_order_id"
    t.index ["org_id", "status"], name: "index_order_returns_on_org_id_and_status"
    t.index ["org_id"], name: "index_order_returns_on_org_id"
    t.index ["received_by_id"], name: "index_order_returns_on_received_by_id"
    t.index ["user_id", "status"], name: "index_order_returns_on_user_id_and_status"
    t.index ["user_id"], name: "index_order_returns_on_user_id"
  end

  create_table "orders", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.bigint "user_id", null: false
    t.string "order_number", null: false
    t.string "status", default: "pending", null: false
    t.decimal "subtotal", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "tax", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "shipping_fee", precision: 12, scale: 2, default: "0.0", null: false
    t.decimal "total", precision: 12, scale: 2, default: "0.0", null: false
    t.string "payment_status", default: "unpaid", null: false
    t.string "payment_method", default: "online", null: false
    t.text "shipping_address"
    t.text "billing_address"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "expires_at"
    t.boolean "inventory_released", default: false, null: false
    t.decimal "discount", precision: 12, scale: 2, default: "0.0", null: false
    t.jsonb "pricing_details", default: {}, null: false
    t.bigint "coupon_id"
    t.string "coupon_code"
    t.string "carrier_name"
    t.string "tracking_number"
    t.string "tracking_url"
    t.datetime "shipped_at"
    t.datetime "delivered_at"
    t.datetime "cancelled_at"
    t.string "cancellation_reason"
    t.string "guest_token_digest"
    t.string "invoice_number"
    t.datetime "invoiced_at"
    t.jsonb "invoice_seller"
    t.integer "return_window_days"
    t.index ["coupon_id"], name: "index_orders_on_coupon_id"
    t.index ["guest_token_digest"], name: "index_orders_on_guest_token_digest"
    t.index ["order_number"], name: "index_orders_on_order_number", unique: true
    t.index ["org_id", "created_at"], name: "index_orders_on_org_id_and_created_at"
    t.index ["org_id", "invoice_number"], name: "index_orders_on_org_id_and_invoice_number", unique: true, where: "(invoice_number IS NOT NULL)"
    t.index ["org_id", "status"], name: "index_orders_on_org_id_and_status"
    t.index ["payment_status", "created_at"], name: "index_orders_on_payment_status_and_created_at"
    t.index ["status", "payment_status", "expires_at"], name: "index_orders_on_status_and_payment_status_and_expires_at"
    t.index ["tracking_number"], name: "index_orders_on_tracking_number"
    t.index ["user_id", "status"], name: "index_orders_on_user_id_and_status"
    t.check_constraint "discount >= 0::numeric", name: "check_orders_discount_non_negative"
    t.check_constraint "payment_method::text = ANY (ARRAY['online'::character varying::text, 'cash_on_delivery'::character varying::text])", name: "check_orders_payment_method"
    t.check_constraint "shipping_fee >= 0::numeric", name: "check_orders_shipping_fee_non_negative"
    t.check_constraint "subtotal >= 0::numeric", name: "check_orders_subtotal_non_negative"
    t.check_constraint "tax >= 0::numeric", name: "check_orders_tax_non_negative"
    t.check_constraint "total >= 0::numeric", name: "check_orders_total_non_negative"
  end

  create_table "organizations", force: :cascade do |t|
    t.string "name"
    t.string "slug"
    t.boolean "is_active"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "storefront_config", default: {}, null: false
    t.jsonb "business_settings", default: {}, null: false
    t.string "status", default: "draft", null: false
    t.index ["business_settings"], name: "index_organizations_on_business_settings", using: :gin
    t.index ["slug"], name: "index_organizations_on_slug", unique: true
    t.index ["status"], name: "index_organizations_on_status"
    t.index ["storefront_config"], name: "index_organizations_on_storefront_config", using: :gin
  end

  create_table "payment_events", force: :cascade do |t|
    t.string "event_id", null: false
    t.string "event_type", null: false
    t.bigint "payment_id"
    t.string "status", default: "processed"
    t.jsonb "payload"
    t.text "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["event_id"], name: "index_payment_events_on_event_id", unique: true
    t.index ["payment_id"], name: "index_payment_events_on_payment_id"
  end

  create_table "payments", force: :cascade do |t|
    t.bigint "order_id", null: false
    t.string "provider", default: "razorpay", null: false
    t.string "payment_reference"
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.string "currency", default: "INR"
    t.string "status", default: "pending"
    t.jsonb "gateway_response"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "gateway_payment_id"
    t.boolean "financial_discrepancy", default: false, null: false
    t.boolean "requires_manual_review", default: false, null: false
    t.datetime "last_refund_audited_at"
    t.bigint "duplicate_of_payment_id"
    t.datetime "awaiting_capture_since"
    t.index ["duplicate_of_payment_id"], name: "index_payments_on_duplicate_of_payment_id"
    t.index ["financial_discrepancy"], name: "index_payments_on_financial_discrepancy", where: "(financial_discrepancy = true)"
    t.index ["gateway_payment_id"], name: "index_payments_on_gateway_payment_id"
    t.index ["order_id"], name: "index_payments_on_order_id"
    t.index ["order_id"], name: "index_unique_pending_payment_per_order", unique: true, where: "((status)::text = 'pending'::text)"
    t.index ["payment_reference"], name: "index_payments_on_payment_reference", unique: true
    t.index ["requires_manual_review"], name: "index_payments_on_requires_manual_review", where: "(requires_manual_review = true)"
    t.index ["status", "last_refund_audited_at"], name: "index_payments_on_refund_audit_rotation", where: "((status)::text = ANY (ARRAY[('completed'::character varying)::text, ('partially_refunded'::character varying)::text, ('refunded'::character varying)::text]))"
    t.check_constraint "amount > 0::numeric", name: "check_payments_amount_positive"
    t.check_constraint "provider::text = ANY (ARRAY['razorpay'::character varying::text, 'cash_on_delivery'::character varying::text])", name: "check_payments_provider"
  end

  create_table "product_attributes", force: :cascade do |t|
    t.bigint "product_id", null: false
    t.string "key", null: false
    t.string "value", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "product_field_id"
    t.index ["product_field_id"], name: "index_product_attributes_on_product_field_id"
    t.index ["product_id", "key"], name: "index_product_attributes_on_product_id_and_key"
    t.index ["product_id", "product_field_id"], name: "index_product_attributes_on_product_id_and_product_field_id", unique: true, where: "(product_field_id IS NOT NULL)"
    t.index ["product_id"], name: "index_product_attributes_on_product_id"
  end

  create_table "product_fields", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.string "key", null: false
    t.string "label", null: false
    t.string "kind", null: false
    t.string "choices", default: [], null: false, array: true
    t.string "unit"
    t.boolean "filterable", default: false, null: false
    t.boolean "all_products", default: false, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "org_id, lower((label)::text)", name: "index_product_fields_on_org_id_and_lower_label", unique: true
    t.index ["org_id", "key"], name: "index_product_fields_on_org_id_and_key", unique: true
  end

  create_table "product_variants", force: :cascade do |t|
    t.bigint "product_id", null: false
    t.string "sku", null: false
    t.decimal "price", precision: 10, scale: 2, null: false
    t.integer "stock", default: 0, null: false
    t.boolean "is_active", default: true
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "name", null: false
    t.decimal "mrp", precision: 10, scale: 2
    t.index ["is_active", "price"], name: "index_product_variants_on_is_active_and_price"
    t.index ["is_active", "stock"], name: "index_product_variants_on_is_active_and_stock"
    t.index ["product_id"], name: "index_product_variants_on_product_id"
    t.index ["sku"], name: "index_product_variants_on_sku", unique: true
    t.check_constraint "mrp IS NULL OR mrp >= price", name: "check_product_variants_price_within_mrp"
    t.check_constraint "price >= 0::numeric", name: "check_product_variants_price_non_negative"
    t.check_constraint "stock >= 0", name: "check_product_variants_stock_non_negative"
  end

  create_table "products", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.bigint "category_id"
    t.string "name", null: false
    t.text "description"
    t.string "status", default: "active"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "image_url"
    t.integer "reviews_count", default: 0, null: false
    t.decimal "average_rating", precision: 3, scale: 2, default: "0.0", null: false
    t.vector "embedding", limit: 384
    t.string "embedding_source_hash"
    t.datetime "embedded_at"
    t.string "embedding_model"
    t.decimal "gst_rate", precision: 6, scale: 4
    t.string "hsn_code"
    t.string "slug", null: false
    t.text "search_terms"
    t.virtual "search_vector", type: :tsvector, as: "((setweight(to_tsvector('english'::regconfig, (COALESCE(name, ''::character varying))::text), 'A'::\"char\") || setweight(to_tsvector('english'::regconfig, COALESCE(search_terms, ''::text)), 'B'::\"char\")) || setweight(to_tsvector('english'::regconfig, COALESCE(description, ''::text)), 'C'::\"char\"))", stored: true
    t.string "option_names", default: [], null: false, array: true
    t.index "lower((((name)::text || ' '::text) || COALESCE(search_terms, ''::text))) gin_trgm_ops", name: "index_products_on_search_text_trgm", using: :gin
    t.index ["category_id"], name: "index_products_on_category_id"
    t.index ["embedding"], name: "index_products_on_embedding_cosine", opclass: :vector_cosine_ops, using: :hnsw
    t.index ["embedding_model"], name: "index_products_on_embedding_model"
    t.index ["name"], name: "index_products_on_name_trgm", opclass: :gin_trgm_ops, using: :gin
    t.index ["org_id", "slug"], name: "index_products_on_org_id_and_slug", unique: true
    t.index ["org_id"], name: "index_products_on_org_id"
    t.index ["search_vector"], name: "index_products_on_search_vector", using: :gin
    t.index ["status", "created_at"], name: "index_products_on_status_and_created_at"
    t.index ["status"], name: "index_products_on_status"
    t.check_constraint "gst_rate IS NULL OR gst_rate >= 0::numeric AND gst_rate <= 0.40", name: "check_products_gst_rate_range"
  end

  create_table "reconciliation_anomalies", force: :cascade do |t|
    t.string "gateway_refund_id", null: false
    t.bigint "existing_refund_operation_id"
    t.bigint "existing_payment_id"
    t.bigint "conflicting_refund_operation_id"
    t.bigint "conflicting_payment_id"
    t.string "anomaly_type", null: false
    t.text "reason"
    t.jsonb "details"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["conflicting_payment_id"], name: "index_reconciliation_anomalies_on_conflicting_payment_id"
    t.index ["conflicting_refund_operation_id"], name: "idx_on_conflicting_refund_operation_id_792772d0fe"
    t.index ["created_at"], name: "index_reconciliation_anomalies_on_created_at"
    t.index ["existing_payment_id"], name: "index_reconciliation_anomalies_on_existing_payment_id"
    t.index ["existing_refund_operation_id"], name: "index_reconciliation_anomalies_on_existing_refund_operation_id"
    t.index ["gateway_refund_id"], name: "index_reconciliation_anomalies_on_gateway_refund_id"
  end

  create_table "reconciliation_anomaly_resolutions", force: :cascade do |t|
    t.bigint "reconciliation_anomaly_id", null: false
    t.bigint "admin_user_id"
    t.string "resolution_action", null: false
    t.text "notes", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["admin_user_id"], name: "index_reconciliation_anomaly_resolutions_on_admin_user_id"
    t.index ["reconciliation_anomaly_id"], name: "idx_on_reconciliation_anomaly_id_e24a25ef36"
  end

  create_table "refund_operations", force: :cascade do |t|
    t.bigint "payment_id", null: false
    t.bigint "requested_by_id"
    t.string "gateway_refund_id"
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.string "currency", default: "INR"
    t.string "status", default: "requested", null: false
    t.string "idempotency_key", null: false
    t.string "reason"
    t.jsonb "gateway_response"
    t.text "last_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "reconciliation_attempts_count", default: 0, null: false
    t.datetime "last_reconciliation_attempted_at"
    t.datetime "last_gateway_observed_at"
    t.integer "observation_generation", default: 0, null: false
    t.datetime "next_reconciliation_at"
    t.string "last_gateway_status"
    t.string "claim_token"
    t.datetime "claim_started_at"
    t.datetime "claim_expires_at"
    t.boolean "financial_discrepancy", default: false, null: false
    t.decimal "discrepancy_amount", precision: 12, scale: 2
    t.boolean "requires_manual_review", default: false, null: false
    t.text "manual_review_reason"
    t.string "refund_method", default: "razorpay", null: false
    t.string "external_reference"
    t.bigint "order_return_id"
    t.index ["financial_discrepancy"], name: "index_refund_operations_on_discrepancy", where: "(financial_discrepancy = true)"
    t.index ["gateway_refund_id"], name: "index_refund_operations_on_gateway_refund_id"
    t.index ["gateway_refund_id"], name: "index_refund_operations_on_unique_gateway_refund_id", unique: true, where: "(gateway_refund_id IS NOT NULL)"
    t.index ["idempotency_key"], name: "index_refund_operations_on_idempotency_key", unique: true
    t.index ["order_return_id"], name: "index_refund_operations_on_order_return_id"
    t.index ["payment_id"], name: "index_refund_operations_on_payment_id"
    t.index ["requested_by_id"], name: "index_refund_operations_on_requested_by_id"
    t.index ["requires_manual_review"], name: "index_refund_operations_on_manual_review", where: "(requires_manual_review = true)"
    t.index ["status", "claim_expires_at", "next_reconciliation_at"], name: "index_refund_operations_on_claim_poll", where: "((status)::text = ANY (ARRAY[('submitted'::character varying)::text, ('reconciliation_needed'::character varying)::text, ('rate_limited'::character varying)::text]))"
    t.index ["status"], name: "index_refund_operations_on_status"
    t.check_constraint "refund_method::text = ANY (ARRAY['razorpay'::character varying::text, 'upi'::character varying::text, 'bank_transfer'::character varying::text, 'cash'::character varying::text])", name: "check_refund_operations_refund_method"
  end

  create_table "review_reports", force: :cascade do |t|
    t.bigint "review_id", null: false
    t.bigint "user_id", null: false
    t.string "reason", null: false
    t.text "note"
    t.datetime "resolved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["review_id", "user_id"], name: "index_review_reports_on_review_id_and_user_id", unique: true
    t.index ["review_id"], name: "index_review_reports_on_review_id"
    t.index ["review_id"], name: "index_review_reports_open", where: "(resolved_at IS NULL)"
    t.index ["user_id"], name: "index_review_reports_on_user_id"
  end

  create_table "reviews", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.bigint "product_id", null: false
    t.bigint "user_id"
    t.integer "rating", null: false
    t.string "title"
    t.text "body", null: false
    t.string "status", default: "pending", null: false
    t.boolean "is_verified_purchase", default: false, null: false
    t.datetime "moderated_at"
    t.bigint "moderated_by_id"
    t.text "moderation_note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "rejection_reason"
    t.datetime "edited_at"
    t.bigint "order_id"
    t.text "reply_body"
    t.datetime "replied_at"
    t.bigint "replied_by_id"
    t.index ["moderated_by_id"], name: "index_reviews_on_moderated_by_id"
    t.index ["order_id", "product_id"], name: "index_reviews_on_order_id_and_product_id", unique: true, where: "(order_id IS NOT NULL)"
    t.index ["org_id", "status"], name: "index_reviews_on_org_id_and_status"
    t.index ["product_id", "status"], name: "index_reviews_on_product_id_and_status"
    t.index ["product_id", "user_id"], name: "index_reviews_on_product_id_and_user_id", unique: true
    t.index ["replied_by_id"], name: "index_reviews_on_replied_by_id"
    t.index ["user_id"], name: "index_reviews_on_user_id"
    t.check_constraint "rating >= 1 AND rating <= 5", name: "check_reviews_rating_range"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'approved'::character varying::text, 'rejected'::character varying::text])", name: "check_reviews_status_inclusion"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.binary "key", null: false
    t.binary "value", null: false
    t.datetime "created_at", null: false
    t.bigint "key_hash", null: false
    t.integer "byte_size", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "stock_alerts", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "product_id", null: false
    t.bigint "product_variant_id", null: false
    t.datetime "notified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["product_id"], name: "index_stock_alerts_on_product_id"
    t.index ["product_variant_id"], name: "index_stock_alerts_on_product_variant_id"
    t.index ["product_variant_id"], name: "index_stock_alerts_open", where: "(notified_at IS NULL)"
    t.index ["user_id", "product_variant_id"], name: "index_stock_alerts_one_open_per_variant", unique: true, where: "(notified_at IS NULL)"
    t.index ["user_id"], name: "index_stock_alerts_on_user_id"
  end

  create_table "store_pages", force: :cascade do |t|
    t.bigint "org_id", null: false
    t.string "slug", null: false
    t.text "body"
    t.jsonb "entries", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["org_id", "slug"], name: "index_store_pages_on_org_id_and_slug", unique: true
  end

  create_table "user_sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "access_token_hash"
    t.string "refresh_token_hash"
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "expires_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "jti"
    t.datetime "authenticated_at"
    t.datetime "last_refreshed_at"
    t.string "previous_jti"
    t.datetime "rotated_at"
    t.string "retired_jtis", default: [], null: false, array: true
    t.index ["jti"], name: "index_user_sessions_on_jti", unique: true
    t.index ["previous_jti"], name: "index_user_sessions_on_previous_jti"
    t.index ["user_id", "revoked_at"], name: "index_user_sessions_on_user_id_and_revoked_at"
    t.index ["user_id"], name: "index_user_sessions_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "email_address", null: false
    t.string "password_digest", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "org_id", null: false
    t.string "role", default: "customer", null: false
    t.string "name"
    t.string "phone_number"
    t.datetime "email_verified_at"
    t.string "email_verification_token_digest"
    t.datetime "email_verification_sent_at"
    t.datetime "password_changed_at"
    t.datetime "deleted_at"
    t.datetime "invited_at"
    t.datetime "invitation_accepted_at"
    t.index ["deleted_at"], name: "index_users_on_deleted_at"
    t.index ["email_verification_token_digest"], name: "index_users_on_email_verification_token_digest"
    t.index ["org_id", "email_address"], name: "index_users_on_org_id_and_email_address", unique: true, where: "(deleted_at IS NULL)"
    t.index ["org_id", "phone_number"], name: "index_users_on_org_id_and_phone_number", unique: true, where: "((deleted_at IS NULL) AND (phone_number IS NOT NULL) AND ((phone_number)::text <> ''::text))"
    t.index ["org_id", "role"], name: "index_users_on_org_id_and_role"
    t.index ["org_id"], name: "index_users_on_org_id"
    t.check_constraint "role::text = ANY (ARRAY['owner'::character varying::text, 'staff'::character varying::text, 'customer'::character varying::text])", name: "users_role_check"
  end

  create_table "wishlist_items", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "product_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["product_id"], name: "index_wishlist_items_on_product_id"
    t.index ["user_id", "product_id"], name: "index_wishlist_items_on_user_id_and_product_id", unique: true
    t.index ["user_id"], name: "index_wishlist_items_on_user_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "activity_events", "organizations", column: "org_id"
  add_foreign_key "activity_events", "users", column: "actor_id", on_delete: :nullify
  add_foreign_key "addresses", "organizations", column: "org_id"
  add_foreign_key "addresses", "users"
  add_foreign_key "announcements", "organizations", column: "org_id"
  add_foreign_key "banners", "organizations", column: "org_id"
  add_foreign_key "cart_items", "carts"
  add_foreign_key "cart_items", "product_variants"
  add_foreign_key "cart_items", "products"
  add_foreign_key "cart_migrations", "carts"
  add_foreign_key "cart_migrations", "organizations", column: "org_id"
  add_foreign_key "cart_migrations", "users"
  add_foreign_key "carts", "organizations", column: "org_id"
  add_foreign_key "carts", "users"
  add_foreign_key "catalog_words", "organizations", column: "org_id", on_delete: :cascade
  add_foreign_key "categories", "categories", column: "parent_id"
  add_foreign_key "categories", "organizations", column: "org_id"
  add_foreign_key "category_product_fields", "categories", on_delete: :cascade
  add_foreign_key "category_product_fields", "product_fields", on_delete: :cascade
  add_foreign_key "collection_products", "collections", on_delete: :cascade
  add_foreign_key "collection_products", "products", on_delete: :cascade
  add_foreign_key "collections", "organizations", column: "org_id"
  add_foreign_key "coupon_redemptions", "coupons"
  add_foreign_key "coupon_redemptions", "orders"
  add_foreign_key "coupon_redemptions", "users"
  add_foreign_key "coupons", "categories"
  add_foreign_key "coupons", "organizations", column: "org_id"
  add_foreign_key "credit_notes", "orders"
  add_foreign_key "credit_notes", "organizations", column: "org_id"
  add_foreign_key "credit_notes", "payments"
  add_foreign_key "credit_notes", "refund_operations"
  add_foreign_key "homepage_sections", "organizations", column: "org_id"
  add_foreign_key "invoice_sequences", "organizations", column: "org_id"
  add_foreign_key "order_fulfillment_events", "orders"
  add_foreign_key "order_fulfillment_events", "organizations", column: "org_id"
  add_foreign_key "order_fulfillment_events", "users"
  add_foreign_key "order_items", "orders"
  add_foreign_key "order_items", "product_variants"
  add_foreign_key "order_items", "products"
  add_foreign_key "order_return_items", "order_items"
  add_foreign_key "order_return_items", "order_returns"
  add_foreign_key "order_returns", "orders"
  add_foreign_key "order_returns", "organizations", column: "org_id"
  add_foreign_key "order_returns", "users"
  add_foreign_key "order_returns", "users", column: "actioned_by_id"
  add_foreign_key "order_returns", "users", column: "received_by_id"
  add_foreign_key "orders", "coupons", on_delete: :nullify
  add_foreign_key "orders", "organizations", column: "org_id"
  add_foreign_key "orders", "users"
  add_foreign_key "payment_events", "payments"
  add_foreign_key "payments", "orders"
  add_foreign_key "payments", "payments", column: "duplicate_of_payment_id"
  add_foreign_key "product_attributes", "product_fields", on_delete: :nullify
  add_foreign_key "product_attributes", "products"
  add_foreign_key "product_fields", "organizations", column: "org_id"
  add_foreign_key "product_variants", "products"
  add_foreign_key "products", "categories"
  add_foreign_key "products", "organizations", column: "org_id"
  add_foreign_key "reconciliation_anomalies", "payments", column: "conflicting_payment_id", on_delete: :restrict
  add_foreign_key "reconciliation_anomalies", "payments", column: "existing_payment_id", on_delete: :restrict
  add_foreign_key "reconciliation_anomalies", "refund_operations", column: "conflicting_refund_operation_id", on_delete: :restrict
  add_foreign_key "reconciliation_anomalies", "refund_operations", column: "existing_refund_operation_id", on_delete: :restrict
  add_foreign_key "reconciliation_anomaly_resolutions", "reconciliation_anomalies", on_delete: :restrict
  add_foreign_key "reconciliation_anomaly_resolutions", "users", column: "admin_user_id"
  add_foreign_key "refund_operations", "order_returns"
  add_foreign_key "refund_operations", "payments"
  add_foreign_key "refund_operations", "users", column: "requested_by_id"
  add_foreign_key "review_reports", "reviews", on_delete: :cascade
  add_foreign_key "review_reports", "users", on_delete: :cascade
  add_foreign_key "reviews", "orders"
  add_foreign_key "reviews", "organizations", column: "org_id"
  add_foreign_key "reviews", "products"
  add_foreign_key "reviews", "users"
  add_foreign_key "reviews", "users", column: "moderated_by_id"
  add_foreign_key "reviews", "users", column: "replied_by_id", on_delete: :nullify
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "stock_alerts", "product_variants", on_delete: :cascade
  add_foreign_key "stock_alerts", "products", on_delete: :cascade
  add_foreign_key "stock_alerts", "users", on_delete: :cascade
  add_foreign_key "store_pages", "organizations", column: "org_id"
  add_foreign_key "user_sessions", "users"
  add_foreign_key "users", "organizations", column: "org_id"
  add_foreign_key "wishlist_items", "products"
  add_foreign_key "wishlist_items", "users"
end
