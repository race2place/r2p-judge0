require_relative "../../app/services/r2p/evaluation_runner"
require_relative "../../app/services/r2p/request"

# Enforce the site's lower caps on the actual suite admitted by the API.
payload = {schema_version: 1, request_id: "policy", mode: "submit", language_id: 54,
  source_code: "#include <stdio.h>\nint main(){int n; scanf(\"%d\",&n);printf(\"%d\",n);}",
  test_cases: 7.times.map { |i| {id: "c#{i}", stdin: i.to_s} }}
request = R2p::Request.new(payload.to_json)
raise unless request.limits == {"cpu_time_limit" => 1.0, "wall_time_limit" => 3.0, "memory_limit" => 196608}
limits = {cpu: request.limits["cpu_time_limit"], wall: request.limits["wall_time_limit"],
  memory: request.limits["memory_limit"], processes: 16}
result = R2p::EvaluationRunner.new.evaluate(JSON.parse(request.source), request.cases.map(&:last), limits: limits)
raise unless result[:results].map { |r| Base64.strict_decode64(r[:stdout_base64]) } == %w[0 1 2 3 4 5 6]
begin
  R2p::Request.new(payload.merge(test_cases: payload[:test_cases] + [{id: "extra", stdin: ""}]).to_json)
  raise "accepted an eighth case"
rescue R2p::Request::Invalid
  puts "seven cases passed under configured limits, eighth refused"
end
