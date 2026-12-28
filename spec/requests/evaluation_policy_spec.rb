require "rails_helper"

RSpec.describe "Configured evaluation policy", type: :request do
  before do
    stub_const("R2p::Configuration::CASE_COUNT", 7)
    stub_const("R2p::Configuration::CPU_MAX", 3)
    stub_const("R2p::Configuration::WALL_MAX", 4)
    stub_const("R2p::Configuration::MEMORY_MAX", 196608)
    @saved = ENV.to_h.slice("R2P_ENABLED", "R2P_CLIENTS", "R2P_EVALUATIONS_ONLY")
    ENV.update("R2P_ENABLED" => "true", "R2P_CLIENTS" => "test=#{'x' * 40}", "R2P_EVALUATIONS_ONLY" => "true")
  end

  after do
    %w[R2P_ENABLED R2P_CLIENTS R2P_EVALUATIONS_ONLY].each { |name| ENV.delete(name) }
    ENV.update(@saved)
  end

  it "advertises and enforces overrides, including nonstandard case counts" do
    headers = {"X-R2P-Token" => "x" * 40}
    get "/evaluations/capabilities", headers: headers
    caps = JSON.parse(response.body)
    expect(caps["max_cases"]).to eq(7)
    expect(caps["cpu_seconds"]).to eq([0.1, 3])
    expect(caps["memory_kb"]).to eq([16384, 196608])
    payload = {schema_version: 1, request_id: "policy", language_id: 62, mode: "submit",
      source_code: "class Main {}", test_cases: 7.times.map { |n| {id: n.to_s, stdin: ""} }}
    post "/evaluations", headers: headers, params: payload, as: :json
    expect(response.status).to eq(202)
    expect(Evaluation.first.limits).to eq("cpu_time_limit" => 3.0, "wall_time_limit" => 4.0, "memory_limit" => 196608)
    [payload.merge(test_cases: payload[:test_cases] + [{id: "last", stdin: ""}]),
      payload.merge(limits: {cpu_time_limit: 4}), payload.merge(limits: {memory_limit: 256000}),
      payload.merge(limits: {wall_time_limit: 5})].each do |invalid|
      post "/evaluations", headers: headers, params: invalid, as: :json
      expect(response.status).to eq(422)
    end
    expect(Evaluation.count).to eq(1)
  end

  it "does not expose legacy routes through the evaluation-only listener" do
    get "/submissions"
    expect(response.status).to eq(404)
    post "/submissions/batch", params: {}, as: :json
    expect(response.status).to eq(404)
    expect(Submission.count).to eq(0)
  end
end
