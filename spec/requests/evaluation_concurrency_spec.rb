require "rails_helper"

RSpec.describe "Evaluation concurrency", committed: true do
  # Each thread must see a real committed transaction.

  it "admits only one evaluation and claims it once under concurrent retries" do
    Evaluation.columns
    EvaluationCase.columns
    require_dependency "r2p/configuration"
    payload = R2p::Request.new({schema_version: 1, request_id: "concurrent", mode: "run",
      language_id: 54, source_code: "int main(){}", test_cases: [{id: "x", stdin: ""}]}.to_json)
    tokens = 4.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection { Evaluation.admit("client", payload).token }
      end
    end.each(&:join).map(&:value)
    expect(tokens.uniq.size).to eq(1)
    expect(EvaluationCase.count).to eq(1)
    claims = 4.times.map do
      Thread.new { ActiveRecord::Base.connection_pool.with_connection { Evaluation.claim } }
    end.each(&:join).map(&:value)
    expect(claims.compact.size).to eq(1)
  end
end
