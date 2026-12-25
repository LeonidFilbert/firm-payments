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

ActiveRecord::Schema[8.1].define(version: 2026_12_25_000001) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "firms", id: :serial, force: :cascade do |t|
    t.text "name", null: false
    t.integer "balance_cents", null: false
    t.text "uuid", null: false
    t.index ["uuid"], name: "index_firms_on_uuid", unique: true
    t.check_constraint "balance_cents >= 0", name: "firms_balance_cents_non_negative"
  end

  create_table "payments", id: :serial, force: :cascade do |t|
    t.integer "payer_firm_id", null: false
    t.integer "payee_firm_id", null: false
    t.integer "amount_cents", null: false
    t.text "description", null: false
    t.check_constraint "amount_cents > 0", name: "payments_amount_cents_positive"
  end

  add_foreign_key "payments", "firms", column: "payee_firm_id"
  add_foreign_key "payments", "firms", column: "payer_firm_id"
end
