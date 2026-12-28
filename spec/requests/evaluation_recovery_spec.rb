require "rails_helper"

RSpec.describe "Evaluation leases" do
  let(:owner) { "a" * 32 }
  let(:request) do
    R2p::Request.new({schema_version: 1, request_id: "restart", language_id: 54, mode: "run",
      source_code: "int main(){}", test_cases: [{id: "one", stdin: "1"}]}.to_json)
  end

  it "renews a lease without extending the attempt deadline" do
    Evaluation.admit("test", request)
    job = Evaluation.claim(worker_id: owner)
    deadline = job.deadline_at
    job.update!(lease_until: 2.seconds.from_now)
    job.renew!
    expect(job.lease_until).to be > 2.seconds.from_now
    expect(job.lease_until).to be <= deadline
    expect(job.deadline_at).to eq(deadline)
    job.update!(deadline_at: 1.second.ago)
    expect { job.renew! }.to raise_error(Evaluation::LostLease)
    expect { job.record_case!(0, {status: "executed"}) }.to raise_error(Evaluation::LostLease)
    Evaluation.recover!
    expect(job.reload.status).to eq("internal_error")
  end

  it "recovers only the owning worker's interrupted job and fences the first attempt" do
    Evaluation.admit("test", request)
    original = Evaluation.claim(worker_id: owner)
    original.record_case!(0, {status: "executed"})
    Evaluation.resume_owned!("b" * 32)
    expect(original.reload.status).to eq("running")
    Evaluation.resume_owned!(owner)
    replacement = Evaluation.claim(worker_id: owner)
    expect(replacement.attempt).to eq(2)
    expect(replacement.evaluation_cases.first.result).to be_nil
    expect { original.finish!("completed") }.to raise_error(Evaluation::LostLease)
    Evaluation.resume_owned!(owner)
    expect(replacement.reload.status).to eq("internal_error")
  end

  it "computes a per-attempt deadline from the actual case count and language" do
    [1, 5, 20, 50].each do |count|
      cases = (1..count).map { |n| {id: n.to_s, stdin: ""} }
      input = R2p::Request.new({schema_version: 1, request_id: "n-#{count}", mode: "submit",
        source_code: "int main(){}", language_id: 54, test_cases: cases}.to_json)
      Evaluation.admit("test", input)
      job = Evaluation.claim
      expect(job.deadline_at - Evaluation.database_time).to be_within(1).of(35 + count * 10)
      expect(job.evaluation_cases.count).to eq(count)
    end
  end
end
