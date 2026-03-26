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

ActiveRecord::Schema[7.2].define(version: 2026_03_25_115058) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "plpgsql"

  create_table "payment_logs", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "payment_request_id", null: false
    t.string "event", null: false
    t.text "message"
    t.jsonb "metadata", default: {}
    t.datetime "created_at", null: false
    t.index ["created_at"], name: "index_payment_logs_on_created_at"
    t.index ["event"], name: "index_payment_logs_on_event"
    t.index ["payment_request_id"], name: "index_payment_logs_on_payment_request_id"
  end

  create_table "payment_requests", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "idempotency_key", null: false
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.string "currency", default: "INR", null: false
    t.string "customer_email", null: false
    t.string "description"
    t.integer "status", default: 0, null: false
    t.integer "retry_count", default: 0, null: false
    t.integer "max_retries", default: 3, null: false
    t.text "error_message"
    t.datetime "processed_at"
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_payment_requests_on_created_at"
    t.index ["customer_email"], name: "index_payment_requests_on_customer_email"
    t.index ["idempotency_key"], name: "index_payment_requests_on_idempotency_key", unique: true
    t.index ["status"], name: "index_payment_requests_on_status"
    t.check_constraint "amount > 0::numeric", name: "check_positive_amount"
  end

  add_foreign_key "payment_logs", "payment_requests"
end
