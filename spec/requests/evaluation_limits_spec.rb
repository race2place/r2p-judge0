require "rails_helper"

RSpec.describe R2p::Request do
  let(:payload) do
    {schema_version: 1, request_id: "policy-1", mode: "submit", language_id: 71,
      source_code: "print(input())", test_cases: [{id: "a", stdin: ""}]}
  end

  it "rejects a suite whose worst-case duration exceeds the worker budget" do
    cases = 50.times.map { |n| {id: n.to_s, stdin: ""} }
    request = payload.merge(test_cases: cases)
    expect { described_class.new(request.to_json) }.to raise_error(described_class::Invalid)
    bounded = request.merge(limits: {wall_time_limit: 5.5})
    expect(described_class.new(bounded.to_json).cases.size).to eq(50)
  end

  it "limits aggregate input bytes independently of the per-case cap" do
    cases = 9.times.map { |n| {id: n.to_s, stdin: "a" * 262144} }
    expect { described_class.new(payload.merge(test_cases: cases).to_json) }.to raise_error(described_class::TooLarge)
  end

  it "rejects invalid numeric types and unsupported fields" do
    [{cpu_time_limit: "2"}, {cpu_time_limit: 0}, {wall_time_limit: 1},
      {memory_limit: 40000.5}, {memory_limit: 1}, {network: true}].each do |limits|
      expect { described_class.new(payload.merge(limits: limits).to_json) }.to raise_error(described_class::Invalid)
    end
  end
end
