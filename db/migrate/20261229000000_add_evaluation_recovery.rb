class AddEvaluationRecovery < ActiveRecord::Migration[6.1]
  def change
    add_column :evaluations, :worker_id, :string
    add_column :evaluations, :deadline_at, :datetime
    add_index :evaluations, [:worker_id, :status]
  end
end
