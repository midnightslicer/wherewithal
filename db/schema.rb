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

ActiveRecord::Schema[8.1].define(version: 2026_12_31_000100) do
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

  create_table "alerts_sent", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.string "key", null: false
    t.datetime "created_at", null: false
    t.index ["budget_id", "key"], name: "index_alerts_sent_on_budget_id_and_key", unique: true
  end

  create_table "api_keys", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.integer "user_id", null: false
    t.string "name", null: false
    t.string "token_digest", null: false
    t.string "last_four", null: false
    t.boolean "can_change", default: true, null: false
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["budget_id"], name: "index_api_keys_on_budget_id"
    t.index ["token_digest"], name: "index_api_keys_on_token_digest", unique: true
    t.index ["user_id"], name: "index_api_keys_on_user_id"
  end

  create_table "bank_accounts", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.integer "mercury_connection_id"
    t.string "mercury_id", null: false
    t.string "name", null: false
    t.string "nickname"
    t.string "kind"
    t.string "account_type", default: "deposit", null: false
    t.string "status"
    t.string "last_four"
    t.integer "current_balance_cents"
    t.integer "available_balance_cents"
    t.boolean "included", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "plaid_connection_id"
    t.index ["budget_id"], name: "index_bank_accounts_on_budget_id"
    t.index ["mercury_connection_id", "mercury_id"], name: "index_bank_accounts_on_mercury_connection_id_and_mercury_id", unique: true
    t.index ["mercury_connection_id"], name: "index_bank_accounts_on_mercury_connection_id"
    t.index ["plaid_connection_id", "mercury_id"], name: "index_bank_accounts_on_plaid_connection_id_and_mercury_id", unique: true
  end

  create_table "bank_transactions", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.integer "bank_account_id", null: false
    t.string "mercury_id", null: false
    t.integer "amount_cents", null: false
    t.string "status", null: false
    t.string "kind"
    t.string "counterparty_name"
    t.string "bank_description"
    t.string "note"
    t.string "mercury_category"
    t.datetime "occurred_at", null: false
    t.date "occurred_on", null: false
    t.datetime "posted_at"
    t.string "filed_as"
    t.integer "filed_by_id"
    t.string "filed_via"
    t.datetime "filed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "entered_by_id"
    t.string "filed_by_agent"
    t.string "entered_by_agent"
    t.integer "refund_of_id"
    t.integer "income_source_id"
    t.boolean "other_income", default: false, null: false
    t.index ["bank_account_id"], name: "index_bank_transactions_on_bank_account_id"
    t.index ["budget_id", "filed_as", "occurred_on"], name: "idx_on_budget_id_filed_as_occurred_on_2cba989810"
    t.index ["budget_id", "mercury_id"], name: "index_bank_transactions_on_budget_id_and_mercury_id", unique: true
    t.index ["budget_id", "occurred_on"], name: "index_bank_transactions_on_budget_id_and_occurred_on"
    t.index ["entered_by_id"], name: "index_bank_transactions_on_entered_by_id"
    t.index ["filed_by_id"], name: "index_bank_transactions_on_filed_by_id"
    t.index ["income_source_id"], name: "index_bank_transactions_on_income_source_id"
    t.index ["refund_of_id"], name: "index_bank_transactions_on_refund_of_id"
  end

  create_table "budget_memberships", force: :cascade do |t|
    t.integer "user_id", null: false
    t.integer "budget_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["budget_id"], name: "index_budget_memberships_on_budget_id"
    t.index ["user_id", "budget_id"], name: "index_budget_memberships_on_user_id_and_budget_id", unique: true
    t.index ["user_id"], name: "index_budget_memberships_on_user_id"
  end

  create_table "budgets", force: :cascade do |t|
    t.string "name", null: false
    t.string "time_zone"
    t.datetime "synced_at"
    t.datetime "sync_started_at"
    t.boolean "manual_refresh_available", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "started_by_id"
    t.index ["started_by_id"], name: "index_budgets_on_started_by_id"
  end

  create_table "categories", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["budget_id", "position"], name: "index_categories_on_budget_id_and_position"
    t.index ["budget_id"], name: "index_categories_on_budget_id"
  end

  create_table "filing_rules", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.string "match", null: false
    t.string "filed_as", null: false
    t.integer "category_id"
    t.integer "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "created_by_agent"
    t.integer "income_source_id"
    t.boolean "other_income", default: false, null: false
    t.index ["budget_id", "match"], name: "index_filing_rules_on_budget_id_and_match", unique: true
    t.index ["category_id"], name: "index_filing_rules_on_category_id"
    t.index ["created_by_id"], name: "index_filing_rules_on_created_by_id"
    t.index ["income_source_id"], name: "index_filing_rules_on_income_source_id"
  end

  create_table "income_sources", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["budget_id"], name: "index_income_sources_on_budget_id"
  end

  create_table "invitations", force: :cascade do |t|
    t.integer "budget_id"
    t.integer "invited_by_id"
    t.string "email"
    t.string "note"
    t.string "token", null: false
    t.datetime "expires_at", null: false
    t.datetime "accepted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["budget_id"], name: "index_invitations_on_budget_id"
    t.index ["email"], name: "index_invitations_on_email"
    t.index ["invited_by_id"], name: "index_invitations_on_invited_by_id"
    t.index ["token"], name: "index_invitations_on_token", unique: true
  end

  create_table "mercury_connections", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.integer "added_by_id"
    t.string "name", null: false
    t.text "api_token"
    t.string "environment", default: "production", null: false
    t.string "organization_kind"
    t.string "organization_name"
    t.datetime "synced_at"
    t.string "last_error"
    t.datetime "failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["added_by_id"], name: "index_mercury_connections_on_added_by_id"
    t.index ["budget_id"], name: "index_mercury_connections_on_budget_id"
  end

  create_table "mixed_payees", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.string "match", null: false
    t.integer "created_by_id"
    t.string "created_by_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["budget_id", "match"], name: "index_mixed_payees_on_budget_id_and_match", unique: true
    t.index ["budget_id"], name: "index_mixed_payees_on_budget_id"
    t.index ["created_by_id"], name: "index_mixed_payees_on_created_by_id"
  end

  create_table "month_incomes", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.date "month", null: false
    t.integer "amount_cents", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["budget_id", "month"], name: "index_month_incomes_on_budget_id_and_month", unique: true
    t.index ["budget_id"], name: "index_month_incomes_on_budget_id"
  end

  create_table "notification_preferences", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "category", null: false
    t.boolean "push", null: false
    t.boolean "email", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id", "category"], name: "index_notification_preferences_on_user_id_and_category", unique: true
  end

  create_table "passkeys", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "external_id", null: false
    t.binary "public_key", null: false
    t.integer "algorithm", null: false
    t.integer "sign_count", default: 0, null: false
    t.string "transports"
    t.boolean "backed_up", default: false, null: false
    t.string "name", null: false
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["external_id"], name: "index_passkeys_on_external_id", unique: true
    t.index ["user_id"], name: "index_passkeys_on_user_id"
  end

  create_table "paybacks", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.integer "bank_transaction_id", null: false
    t.integer "payment_transaction_id"
    t.string "name", null: false
    t.integer "owed_cents", null: false
    t.integer "paid_cents", default: 0, null: false
    t.string "method"
    t.string "note", limit: 500
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["bank_transaction_id"], name: "index_paybacks_on_bank_transaction_id"
    t.index ["budget_id"], name: "index_paybacks_on_budget_id"
    t.index ["payment_transaction_id"], name: "index_paybacks_on_payment_transaction_id", unique: true
  end

  create_table "plaid_connections", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.integer "added_by_id"
    t.string "name", null: false
    t.string "institution_id"
    t.string "institution_name"
    t.string "item_id", null: false
    t.text "access_token"
    t.text "sync_cursor"
    t.boolean "needs_sign_in", default: false, null: false
    t.datetime "synced_at"
    t.string "last_error"
    t.datetime "failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["added_by_id"], name: "index_plaid_connections_on_added_by_id"
    t.index ["budget_id"], name: "index_plaid_connections_on_budget_id"
    t.index ["item_id"], name: "index_plaid_connections_on_item_id", unique: true
  end

  create_table "plan_changes", force: :cascade do |t|
    t.integer "budget_id", null: false
    t.string "item_type", null: false
    t.integer "item_id", null: false
    t.date "month", null: false
    t.boolean "only_month", default: false, null: false
    t.boolean "off", default: false, null: false
    t.json "settings", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["budget_id"], name: "index_plan_changes_on_budget_id"
    t.index ["item_type", "item_id", "month", "only_month"], name: "index_plan_changes_on_item_and_month", unique: true
  end

  create_table "push_subscriptions", force: :cascade do |t|
    t.integer "user_id", null: false
    t.text "endpoint", null: false
    t.text "p256dh", null: false
    t.text "auth", null: false
    t.string "user_agent"
    t.datetime "last_used_at"
    t.string "last_error"
    t.datetime "failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["endpoint"], name: "index_push_subscriptions_on_endpoint", unique: true
    t.index ["user_id"], name: "index_push_subscriptions_on_user_id"
  end

  create_table "settings", force: :cascade do |t|
    t.string "key", null: false
    t.text "value"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_settings_on_key", unique: true
  end

  create_table "sign_in_links", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "token_digest", null: false
    t.string "code_digest"
    t.integer "code_attempts", default: 0, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_sign_in_links_on_token_digest", unique: true
    t.index ["user_id"], name: "index_sign_in_links_on_user_id"
  end

  create_table "transaction_slices", force: :cascade do |t|
    t.integer "bank_transaction_id", null: false
    t.integer "category_id", null: false
    t.integer "amount_cents", null: false
    t.string "note", limit: 500
    t.text "items", default: "[]", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["bank_transaction_id", "position"], name: "index_transaction_slices_on_bank_transaction_id_and_position"
    t.index ["bank_transaction_id"], name: "index_transaction_slices_on_bank_transaction_id"
    t.index ["category_id"], name: "index_transaction_slices_on_category_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.string "remember_token"
    t.string "first_name"
    t.string "color", default: "#6366f1", null: false
    t.boolean "admin", default: false, null: false
    t.text "otp_secret"
    t.datetime "otp_enabled_at"
    t.integer "otp_last_used_step"
    t.text "otp_recovery_codes"
    t.string "webauthn_id"
    t.string "session_token"
    t.integer "quiet_hours_start"
    t.integer "quiet_hours_end"
    t.datetime "notifications_paused_until"
    t.string "last_seen_version"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "last_name"
    t.integer "budget_allowance", default: 0, null: false
    t.index ["admin"], name: "index_users_on_admin"
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["webauthn_id"], name: "index_users_on_webauthn_id", unique: true
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "alerts_sent", "budgets", on_delete: :cascade
  add_foreign_key "api_keys", "budgets"
  add_foreign_key "api_keys", "users"
  add_foreign_key "bank_accounts", "budgets"
  add_foreign_key "bank_accounts", "mercury_connections"
  add_foreign_key "bank_accounts", "plaid_connections"
  add_foreign_key "bank_transactions", "bank_accounts"
  add_foreign_key "bank_transactions", "bank_transactions", column: "refund_of_id"
  add_foreign_key "bank_transactions", "budgets"
  add_foreign_key "bank_transactions", "users", column: "entered_by_id", on_delete: :nullify
  add_foreign_key "bank_transactions", "users", column: "filed_by_id", on_delete: :nullify
  add_foreign_key "budget_memberships", "budgets"
  add_foreign_key "budget_memberships", "users"
  add_foreign_key "budgets", "users", column: "started_by_id", on_delete: :nullify
  add_foreign_key "categories", "budgets"
  add_foreign_key "filing_rules", "budgets"
  add_foreign_key "filing_rules", "categories", on_delete: :cascade
  add_foreign_key "filing_rules", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "income_sources", "budgets"
  add_foreign_key "invitations", "budgets"
  add_foreign_key "invitations", "users", column: "invited_by_id"
  add_foreign_key "mercury_connections", "budgets"
  add_foreign_key "mercury_connections", "users", column: "added_by_id", on_delete: :nullify
  add_foreign_key "mixed_payees", "budgets", on_delete: :cascade
  add_foreign_key "mixed_payees", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "month_incomes", "budgets"
  add_foreign_key "notification_preferences", "users"
  add_foreign_key "passkeys", "users"
  add_foreign_key "paybacks", "bank_transactions", column: "payment_transaction_id", on_delete: :nullify
  add_foreign_key "paybacks", "bank_transactions", on_delete: :cascade
  add_foreign_key "paybacks", "budgets", on_delete: :cascade
  add_foreign_key "plaid_connections", "budgets"
  add_foreign_key "plaid_connections", "users", column: "added_by_id", on_delete: :nullify
  add_foreign_key "plan_changes", "budgets", on_delete: :cascade
  add_foreign_key "push_subscriptions", "users"
  add_foreign_key "sign_in_links", "users"
  add_foreign_key "transaction_slices", "bank_transactions", on_delete: :cascade
  add_foreign_key "transaction_slices", "categories", on_delete: :restrict
end
