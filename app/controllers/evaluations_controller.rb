class EvaluationsController < ApplicationController
  before_action :authenticate_client
  before_action :check_maintenance, only: :create
  rescue_from R2p::Request::Invalid do |error|
    render json: {error: "invalid_request"}, status: error.is_a?(R2p::Request::TooLarge) ? 413 : 422
  end
  rescue_from Evaluation::Conflict do
    render json: {error: "request_id_conflict"}, status: 409
  end
  rescue_from Evaluation::Full do
    response.set_header("Retry-After", "5")
    render json: {error: "queue_full"}, status: 429
  end

  def capabilities
    languages = R2p::Languages::NAMES.map do |id, name|
      {id: id, name: name, defaults: R2p::Request.defaults(id),
        min_memory_kb: [62, 63].include?(id) ? 131072 : 16384}
    end
    render json: {schema_version: 1, languages: languages,
      stage_id: ENV["R2P_STAGE_ID"],
      input_modes: ["source_code", "source_archive"], max_archive_bytes: 1048576, max_expanded_bytes: 8388608, max_files: 100,
      max_cases: R2p::Configuration::CASE_COUNT, max_source_bytes: 262144, max_stdin_bytes: 262144,
      total_stdin_bytes: 2097152, max_request_bytes: R2p::Request::MAX_BYTES,
      max_output_bytes_per_stream: 65536, cpu_seconds: [0.1, R2p::Configuration::CPU_MAX],
      wall_seconds: [1, R2p::Configuration::WALL_MAX], memory_kb: [16384, R2p::Configuration::MEMORY_MAX], max_job_seconds: R2p::Configuration::JOB_SECONDS}
  end

  def health
    counts = Evaluation.active.where(client: @client).group(:status).count
    render json: {queued: counts.fetch("queued", 0), running: counts.fetch("running", 0),
      client_capacity: R2p::Configuration::CLIENT_DEPTH, retention_hours: R2p::Configuration::RETENTION_HOURS}
  end

  def create
    return head :unsupported_media_type unless request.media_type == "application/json"
    payload = R2p::Request.new(request.body.read(R2p::Request::MAX_BYTES + 1))
    job = Evaluation.admit(@client, payload)
    render json: job.response.slice(:schema_version, :token, :status, :case_count), status: :accepted
  end

  def show
    job = Evaluation.find_by(client: @client, token: request.path_parameters[:token])
    return head :not_found unless job
    render json: job.response
  end

  private

  def authenticate_client
    response.set_header("Cache-Control", "no-store")
    return head :not_found unless ENV["R2P_ENABLED"] == "true"
    provided = request.headers["X-R2P-Token"].to_s
    return head :unauthorized if provided.bytesize < 32 || provided.bytesize > 256
    matches = ENV.fetch("R2P_CLIENTS", "").split.filter_map do |entry|
      client, secret = entry.split("=", 2)
      next unless R2p::Request::ID.match?(client) && secret && secret.bytesize >= 32
      client if ActiveSupport::SecurityUtils.secure_compare(secret, provided)
    end
    @client = matches.uniq.one? && matches.first
    head :unauthorized unless @client
  end
end
