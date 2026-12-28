require_relative "../../app/services/r2p/evaluation_runner"

# Kill the worker between two boxes, after a successful compile and first run.
# The dedicated guest is disposable and contains no other jobs.
reader, writer = IO.pipe
pid = fork do
  reader.close
  runner = R2p::EvaluationRunner.new
  runner.evaluate("int main(){return 0;}", ["", ""]) do |position, _|
    next unless position.zero?
    writer.write("ready")
    writer.close
    sleep 30
  end
end
writer.close
raise unless reader.read(5) == "ready"
Process.kill("KILL", pid)
Process.wait(pid)
raise unless R2p::Sandbox.clean?
begin
  R2p::Sandbox.reserve { raise "stale slot reused" }
  raise "reservation allowed"
rescue R2p::Sandbox::Failure
  puts "interrupted worker left a quarantined slot and no active boxes"
end
