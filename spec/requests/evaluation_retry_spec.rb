require "rails_helper"

RSpec.describe "Evaluation retries" do
  it "clears the previous attempt once, fences a stale writer and stops after two attempts" do
    payload = R2p::Request.new({schema_version: 1, request_id: "retry", mode: "run",
      language_id: 54, source_code: "int main(){}", test_cases: [{id: "a", stdin: "x"}]}.to_json)
    Evaluation.admit("client", payload)
    first = Evaluation.claim
    first.record_case!(0, {status: "executed"})
    expect(first.retry_after_cleanup!).to be(true)
    second = Evaluation.claim
    expect(second.attempt).to eq(2)
    expect(second.evaluation_cases.first.result).to be_nil
    expect(second.evaluation_cases.first.stdin).to eq("x")
    expect { first.record_case!(0, {status: "executed"}) }.to raise_error(Evaluation::LostLease)
    expect(second.retry_after_cleanup!).to be(false)
    second.finish!("internal_error")
    expect(second.response[:results].first["status"]).to eq("not_run")
  end
end
