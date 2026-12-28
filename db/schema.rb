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

ActiveRecord::Schema.define(version: 2026_12_30_000000) do

  # These are extensions that must be enabled in order to support this database
  enable_extension "plpgsql"

  create_table "clients", id: :string, force: :cascade do |t|
  end

  create_table "evaluation_cases", force: :cascade do |t|
    t.bigint "evaluation_id", null: false
    t.string "case_id", null: false
    t.integer "position", null: false
    t.binary "stdin"
    t.jsonb "result"
    t.integer "attempt"
    t.index ["evaluation_id", "case_id"], name: "index_evaluation_cases_on_evaluation_id_and_case_id", unique: true
    t.index ["evaluation_id", "position"], name: "index_evaluation_cases_on_evaluation_id_and_position", unique: true
    t.index ["evaluation_id"], name: "index_evaluation_cases_on_evaluation_id"
  end

  create_table "evaluations", force: :cascade do |t|
    t.string "token", null: false
    t.string "client", null: false
    t.string "request_id", null: false
    t.string "fingerprint", null: false
    t.integer "language_id", null: false
    t.string "mode", null: false
    t.jsonb "limits", null: false
    t.binary "source"
    t.string "status", default: "queued", null: false
    t.integer "attempt", default: 0, null: false
    t.datetime "lease_until"
    t.datetime "finished_at"
    t.jsonb "compilation"
    t.datetime "created_at", precision: 6, null: false
    t.datetime "updated_at", precision: 6, null: false
    t.string "worker_id"
    t.datetime "deadline_at"
    t.datetime "claimed_at", precision: 6
    t.index ["worker_id"], name: "one_running_evaluation_per_worker", unique: true, where: "(((status)::text = 'running'::text) AND (worker_id IS NOT NULL))"
    t.index ["client", "request_id"], name: "index_evaluations_on_client_and_request_id", unique: true
    t.index ["finished_at"], name: "index_evaluations_on_finished_at"
    t.index ["status", "lease_until"], name: "index_evaluations_on_status_and_lease_until"
    t.index ["token"], name: "index_evaluations_on_token", unique: true
    t.index ["worker_id", "status"], name: "index_evaluations_on_worker_id_and_status"
  end

  create_table "languages", id: :serial, force: :cascade do |t|
    t.string "name"
    t.string "compile_cmd"
    t.string "run_cmd"
    t.string "source_file"
    t.boolean "is_archived", default: false
  end

  create_table "submissions", id: :serial, force: :cascade do |t|
    t.text "source_code"
    t.integer "language_id"
    t.text "stdin"
    t.text "expected_output"
    t.text "stdout"
    t.integer "status_id"
    t.datetime "created_at"
    t.datetime "finished_at"
    t.decimal "time"
    t.integer "memory"
    t.text "stderr"
    t.string "token"
    t.integer "number_of_runs"
    t.decimal "cpu_time_limit"
    t.decimal "cpu_extra_time"
    t.decimal "wall_time_limit"
    t.integer "memory_limit"
    t.integer "stack_limit"
    t.integer "max_processes_and_or_threads"
    t.boolean "enable_per_process_and_thread_time_limit"
    t.boolean "enable_per_process_and_thread_memory_limit"
    t.integer "max_file_size"
    t.text "compile_output"
    t.integer "exit_code"
    t.integer "exit_signal"
    t.text "message"
    t.decimal "wall_time"
    t.string "compiler_options"
    t.string "command_line_arguments"
    t.boolean "redirect_stderr_to_stdout"
    t.string "callback_url"
    t.binary "additional_files"
    t.boolean "enable_network"
    t.datetime "started_at"
    t.datetime "queued_at"
    t.datetime "updated_at"
    t.string "queue_host"
    t.string "execution_host"
    t.index ["token"], name: "index_submissions_on_token"
  end

  add_foreign_key "evaluation_cases", "evaluations", on_delete: :cascade
end
