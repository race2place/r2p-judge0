class TrackEvaluationClaims < ActiveRecord::Migration[6.1]
  def change
    add_column :evaluations, :claimed_at, :datetime, precision: 6
    add_index :evaluations, :worker_id, unique: true, where: "status = 'running' AND worker_id IS NOT NULL",
      name: "one_running_evaluation_per_worker"
  end
end
