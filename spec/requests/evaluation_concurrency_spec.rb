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

  it "distributes distinct jobs and fences interrupted attempts across workers" do
    ids = 12.times.map do |i|
      payload = R2p::Request.new({schema_version: 1, request_id: "suite-#{i}", mode: "run",
        language_id: 54, source_code: "int main(){}", test_cases: [{id: "case", stdin: i.to_s}]}.to_json)
      Evaluation.admit("client", payload).id
    end
    owners = 6.times.map { SecureRandom.hex(16) }
    claims = owners.map do |owner|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection { Evaluation.claim(worker_id: owner) }
      end
    end.map(&:value)
    expect(claims.map(&:id).uniq.size).to eq(6)
    expect(claims.map(&:worker_id)).to eq(owners)
    expect(claims.all? { |job| job.claimed_at >= job.created_at }).to be(true)
    expect { Evaluation.claim(worker_id: owners.first) }.to raise_error(ActiveRecord::RecordNotUnique)
    interrupted = claims.first
    interrupted.record_case!(0, {status: "executed"})
    Evaluation.resume_owned!(owners.first)
    replacement = Evaluation.claim(worker_id: owners.first)
    expect(replacement.id).to eq(interrupted.id)
    expect(replacement.evaluation_cases.first.result).to be_nil
    expect { interrupted.record_case!(0, {status: "executed"}) }.to raise_error(Evaluation::LostLease)
    expect(Evaluation.where(status: "running").pluck(:id)).to match_array(claims.map(&:id))
    expect(Evaluation.where(status: "queued").count).to eq(ids.size - claims.size)
  end
end
