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

ActiveRecord::Schema[8.1].define(version: 2026_12_22_120000) do
  create_table "suggestions", force: :cascade do |t|
    t.string "angle"
    t.datetime "created_at", null: false
    t.text "idea"
    t.float "kept_ratio"
    t.string "kind", null: false
    t.string "post_author"
    t.string "post_author_headline"
    t.text "post_excerpt"
    t.string "post_url"
    t.string "provider"
    t.datetime "published_at"
    t.text "published_text"
    t.string "status", default: "suggested", null: false
    t.text "suggested_text", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_suggestions_on_created_at"
    t.index ["kind", "status"], name: "index_suggestions_on_kind_and_status"
  end
end
