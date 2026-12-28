module R2p
  class Worker
    def self.process_one(worker_id: nil)
      job = Evaluation.claim(worker_id: worker_id)
      return false unless job
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      queue_time = job.claimed_at - job.created_at
      deadline = Deadline.new(job.deadline_at - Evaluation.database_time,
        heartbeat: lambda do
          job.renew!
          Supervisor.mark_ready if worker_id
        end, interval: Configuration::LEASE_SECONDS / 3.0)
      limits = job.limits
      policy = {cpu: limits.fetch("cpu_time_limit"), wall: limits.fetch("wall_time_limit"),
        memory: limits.fetch("memory_limit"), processes: job.language_id == 62 ? 64 : 16}
      inputs = job.evaluation_cases.pluck(:stdin)
      source = JSON.parse(job.source)
      database_failure = nil
      result = EvaluationRunner.new.evaluate(source, inputs, limits: policy, language_id: job.language_id, deadline: deadline) do |position, evidence|
        deadline.check!
        begin
          job.record_case!(position, evidence)
        rescue ActiveRecord::Deadlocked, ActiveRecord::SerializationFailure => error
          database_failure = error
          next :stop
        end
        Rails.logger.info({event: "evaluation_case", id: job.id, position: position,
          status: evidence[:status], cpu: evidence[:cpu_time_seconds], memory_kb: evidence[:memory_kb]}.to_json)
      end
      raise database_failure if database_failure
      deadline.check!
      compile = result.fetch(:compilation)
      state = case compile[:status]
              when "executed" then "completed"
              when "runtime_error" then "compilation_error"
              else "compilation_limit_exceeded"
              end
      job.finish!(state, preparation: compile.merge(status: state == "completed" ? "success" : state))
      Rails.logger.info({event: "evaluation_finished", id: job.id, status: state,
        queue_seconds: queue_time,
        elapsed_seconds: Process.clock_gettime(Process::CLOCK_MONOTONIC) - started,
        preparation_seconds: compile[:wall_time_seconds], cases: result[:results].size}.to_json)
      true
    rescue ActiveRecord::Deadlocked, ActiveRecord::SerializationFailure
      raise unless job
      if Sandbox.available? && job.retry_after_cleanup!
        Rails.logger.warn({event: "evaluation_retry", id: job.id, attempt: job.attempt}.to_json)
      else
        job.finish!("internal_error")
      end
      true
    rescue Evaluation::LostLease
      false
    rescue StandardError => error
      raise unless job
      Rails.logger.error({event: "evaluation_failure", id: job.id, error: error.class.name}.to_json)
      begin
        job.finish!("internal_error", recovery: true)
      rescue Evaluation::LostLease
        # A recovery transaction already finalized this attempt.
      end
      raise if error.is_a?(Sandbox::Failure) || error.is_a?(Deadline::Exceeded)
      true
    end
  end
end
