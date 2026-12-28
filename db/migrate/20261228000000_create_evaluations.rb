class CreateEvaluations < ActiveRecord::Migration[6.1]
  def change
    create_table :evaluations do |t|
      t.string :token, null: false, index: {unique: true}
      t.string :client, null: false
      t.string :request_id, null: false
      t.string :fingerprint, null: false
      t.integer :language_id, null: false
      t.string :mode, null: false
      t.jsonb :limits, null: false
      t.binary :source
      t.string :status, null: false, default: "queued"
      t.integer :attempt, null: false, default: 0
      t.datetime :lease_until
      t.datetime :finished_at
      t.jsonb :compilation
      t.timestamps
      t.index [:client, :request_id], unique: true
      t.index [:status, :lease_until]
      t.index :finished_at
    end
    create_table :evaluation_cases do |t|
      t.references :evaluation, null: false, foreign_key: {on_delete: :cascade}
      t.string :case_id, null: false
      t.integer :position, null: false
      t.binary :stdin
      t.jsonb :result
      t.integer :attempt
      t.index [:evaluation_id, :case_id], unique: true
      t.index [:evaluation_id, :position], unique: true
    end
  end
end
