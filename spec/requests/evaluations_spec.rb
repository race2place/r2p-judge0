require "rails_helper"

RSpec.describe "Evaluations", type: :request do
  let(:secret) { "a" * 40 }
  let(:headers) { {"X-R2P-Token" => secret} }
  let(:payload) do
    {schema_version: 1, request_id: "test-1", mode: "submit", language_id: 54,
      source_code: "int main(){}", test_cases: [{id: "first", stdin: "a\n"}, {id: "second", stdin: ""}]}
  end

  around do |example|
    saved = ENV.to_h.slice("R2P_ENABLED", "R2P_CLIENTS")
    ENV["R2P_ENABLED"] = "true"
    ENV["R2P_CLIENTS"] = "a=#{secret} b=#{'b' * 40}"
    example.run
  ensure
    ENV.delete("R2P_ENABLED")
    ENV.delete("R2P_CLIENTS")
    ENV.update(saved)
  end

  it "rejects oversized bodies before parsing and excludes unsupported source combinations" do
    post "/evaluations", params: "x" * (R2p::Request::MAX_BYTES + 1), headers: headers.merge("CONTENT_TYPE" => "application/json")
    expect(response.status).to eq(413)
    post "/evaluations", params: payload.merge(source_archive: {}), headers: headers, as: :json
    expect(response.status).to eq(422)
    expect(Evaluation.count).to eq(0)
  end

  it "accepts a validated ZIP and preserves its ordered inputs" do
    data = File.binread(Rails.root.join("spec/fixtures/r2p/54.zip"))
    archive = {format: "zip", content_base64: Base64.strict_encode64(data)}
    post "/evaluations", params: payload.except(:source_code).merge(source_archive: archive), headers: headers, as: :json
    expect(response.status).to eq(202)
    expect(JSON.parse(Evaluation.first.source).keys).to eq(%w[helper.cpp main.cpp])
    expect(Evaluation.first.evaluation_cases.pluck(:stdin)).to eq(["a\n", ""])
  end

  it "requires credentials and scopes token lookup" do
    get "/evaluations/capabilities"
    expect(response.status).to eq(401)
    post "/evaluations", params: payload, as: :json, headers: headers
    expect(response.status).to eq(202)
    token = JSON.parse(response.body).fetch("token")
    get "/evaluations/#{token}", headers: {"X-R2P-Token" => "b" * 40}
    expect(response.status).to eq(404)
    get "/evaluations/#{token}", headers: headers
    expect(JSON.parse(response.body)).to include("status" => "queued", "completed_count" => 0)
  end

  it "reuses a token for identical requests and rejects a changed retry" do
    post "/evaluations", params: payload, headers: headers, as: :json
    token = JSON.parse(response.body).fetch("token")
    post "/evaluations", params: payload.merge(limits: {cpu_time_limit: 2}), headers: headers, as: :json
    expect(JSON.parse(response.body).fetch("token")).to eq(token)
    post "/evaluations", params: payload.merge(mode: "run"), headers: headers, as: :json
    expect(response.status).to eq(409)
    expect(Evaluation.count).to eq(1)
  end

  it "rejects invalid inputs without creating jobs" do
    [{language_id: 89}, {test_cases: []}, {test_cases: payload[:test_cases] * 2},
      {limits: {cpu_time_limit: -1}}, {expected_output: "answer"}, {enable_network: true}].each do |change|
      post "/evaluations", params: payload.merge(change), headers: headers, as: :json
      expect(response.status).to eq(422)
    end
    expect(Evaluation.count).to eq(0)
  end

  it "rejects excess queue depth without creating orphan cases" do
    25.times do |i|
      Evaluation.admit("a", R2p::Request.new(payload.merge(request_id: "job-#{i}").to_json))
    end
    post "/evaluations", params: payload, headers: headers, as: :json
    expect(response.status).to eq(429)
    expect(EvaluationCase.count).to eq(50)
  end

  it "fences an expired worker and marks outstanding cases not run" do
    Evaluation.admit("a", R2p::Request.new(payload.to_json))
    job = Evaluation.claim
    expect(Evaluation.claim).to be_nil
    job.record_case!(0, {status: "executed"})
    job.update!(lease_until: 1.minute.ago)
    Evaluation.recover!
    expect { job.record_case!(1, {status: "executed"}) }.to raise_error(Evaluation::LostLease)
    expect(job.reload.response[:results].map { |row| row["status"] }).to eq(%w[executed not_run])
    expect(job.status).to eq("internal_error")
  end
end
