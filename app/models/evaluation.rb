class Evaluation < ApplicationRecord
  class Conflict < StandardError; end
  class Full < StandardError; end
  class LostLease < StandardError; end

  has_many :evaluation_cases, -> { order(:position) }
  scope :active, -> { where(status: %w[queued running]) }

  # The committed row is the durable queue entry. Admission and duplicate
  # detection share a transaction lock across all API processes.
  def self.admit(client, request)
    transaction do
      connection.execute("SELECT pg_advisory_xact_lock(72994531)")
      previous = find_by(client: client, request_id: request.request_id)
      if previous
        raise Conflict unless previous.fingerprint == request.fingerprint
        next previous
      end
      raise Full if active.count >= R2p::Configuration::QUEUE_DEPTH || active.where(client: client).count >= R2p::Configuration::CLIENT_DEPTH
      evaluation = create!(created_at: database_time, client: client, request_id: request.request_id,
        fingerprint: request.fingerprint, token: SecureRandom.hex(32),
        language_id: request.language_id, mode: request.mode, source: request.source,
        limits: request.limits)
      request.cases.each_with_index do |(id, input), position|
        evaluation.evaluation_cases.create!(position: position, case_id: id, stdin: input)
      end
      evaluation
    end
  end

  def self.claim(worker_id: nil)
    transaction do
      job = where(status: "queued").order(:id).lock("FOR UPDATE SKIP LOCKED").first
      next unless job
      now = database_time
      budget = R2p::Request.budget(job.language_id, job.evaluation_cases.count, job.limits)
      deadline = now + [budget, R2p::Configuration::JOB_SECONDS].min
      job.update!(status: "running", claimed_at: now, attempt: job.attempt + 1, worker_id: worker_id,
        deadline_at: deadline, lease_until: [deadline, now + R2p::Configuration::LEASE_SECONDS].min)
      job
    end
  end

  def self.database_time
    connection.select_value("SELECT clock_timestamp()").to_time
  end

  def renew!
    fenced do
      now = self.class.database_time
      update!(lease_until: [deadline_at, now + R2p::Configuration::LEASE_SECONDS].min)
    end
  end

  # Only the exclusive local worker supervisor calls this after slot recovery.
  def self.resume_owned!(worker_id)
    raise ArgumentError unless worker_id&.match?(/\A[0-9a-f]{32}\z/)
    where(status: "running", worker_id: worker_id).find_each do |job|
      job.with_lock do
        next unless job.status == "running" && job.worker_id == worker_id
        unless job.deadline_at && job.deadline_at > database_time && job.attempt < 2
          job.finish!("internal_error", recovery: true)
          next
        end
        job.retry_after_cleanup!(recovery: true)
      end
    end
  end

  def self.recover!
    where(status: "running").where("lease_until <= clock_timestamp() OR deadline_at <= clock_timestamp()").find_each do |job|
      job.with_lock do
        next unless job.status == "running" && job.expired?
        job.finish!("internal_error", recovery: true)
      end
    end
    where("finished_at < ?", R2p::Configuration::RETENTION_HOURS.hours.ago).delete_all
  end

  def expired?
    now = self.class.database_time
    !lease_until || lease_until <= now || (deadline_at && deadline_at <= now)
  end

  def retry_after_cleanup!(recovery: false)
    fenced(recovery: recovery) do
      next false if attempt >= 2
      evaluation_cases.update_all(result: nil, attempt: nil)
      update!(status: "queued", claimed_at: nil, lease_until: nil, deadline_at: nil, worker_id: nil, compilation: nil)
      true
    end
  end

  def record_case!(position, result)
    fenced do
      item = evaluation_cases.find_by!(position: position, result: nil)
      item.update!(result: result, attempt: attempt)
    end
  end

  def finish!(state, preparation: nil, recovery: false)
    fenced(recovery: recovery) do
      raise LostLease if state == "completed" && evaluation_cases.where(result: nil).exists?
      evaluation_cases.where(result: nil).update_all(result: {status: "not_run"}, attempt: attempt)
      evaluation_cases.update_all(stdin: nil)
      update!(status: state, compilation: preparation, source: nil, lease_until: nil, finished_at: Time.current)
    end
  end

  def response
    items = evaluation_cases.to_a
    data = {schema_version: 1, token: token, status: status, case_count: items.size,
      completed_count: items.count { |item| item.result && item.result["status"] != "not_run" }}
    if finished_at
      data[:compilation] = compilation
      data[:results] = items.map { |item| item.result.merge("id" => item.case_id) }
    end
    data
  end

  private

  def fenced(recovery: false)
    expected = attempt
    with_lock do
      raise LostLease unless status == "running" && attempt == expected
      raise LostLease if !recovery && expired?
      yield
    end
  end
end
