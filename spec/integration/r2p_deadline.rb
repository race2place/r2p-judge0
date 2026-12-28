require_relative "../../app/services/r2p/evaluation_runner"
require_relative "../../app/services/r2p/recovery"

runner = R2p::EvaluationRunner.new
heartbeats = 0
deadline = R2p::Deadline.new(4, heartbeat: -> { heartbeats += 1 }, interval: 0.1)
source = "#include <unistd.h>\nint main(){sleep(10);}"
begin
  runner.evaluate(source, [""], deadline: deadline)
  raise "job deadline was ignored"
rescue R2p::Deadline::Exceeded
  raise unless heartbeats > 1
end
R2p::Recovery.supervise do
  raise unless R2p::Sandbox.clean?
  result = runner.evaluate("int main(){return 0;}", [""])
  raise unless result[:results].first[:status] == "executed"
end
puts "deadline and heartbeat passed, clean slot reused"
