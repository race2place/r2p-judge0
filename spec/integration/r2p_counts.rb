require_relative "../../app/services/r2p/evaluation_runner"
require_relative "../../app/services/r2p/request"

source = "#include <cstdio>\nint main(){int n; if(scanf(\"%d\", &n)!=1)return 1;printf(\"%d\", n*2);}"
runner = R2p::EvaluationRunner.new
[1, 7, 20, 50].each do |count|
  cases = count.times.map { |i| {id: "tc-#{i}", stdin: i.to_s} }
  payload = R2p::Request.new({schema_version: 1, mode: "run", request_id: "n-#{count}",
    language_id: 54, source_code: source, test_cases: cases}.to_json)
  invocations = []
  trace = TracePoint.new(:call) do |event|
    next unless event.defined_class == R2p::Sandbox && event.method_id == :run
    invocations << event.binding.local_variable_get(:command).first
  end
  results = trace.enable { runner.evaluate(JSON.parse(payload.source), payload.cases.map(&:last)) }[:results]
  raise unless invocations.size == count + 1 && invocations.count("./program") == count
  raise unless results.size == count && R2p::Sandbox.clean?
  results.each_with_index do |item, index|
    raise unless item[:status] == "executed" && Base64.strict_decode64(item[:stdout_base64]) == (index * 2).to_s
  end
  puts "verified count=#{count} preparations=1 fresh_runs=#{count}"
end
