require_relative "../../app/services/r2p/evaluation_runner"
require_relative "../../app/services/r2p/recovery"

# The guest owns this slot exclusively. A replacement worker must refuse
# the interrupted slot even after Isolate has stopped the old program.
child = fork do
  Process.groups = []
  Process::GID.change_privilege(1000)
  Process::UID.change_privilege(1000)
  R2p::Recovery.supervise do
    R2p::EvaluationRunner.new.evaluate(%Q{#include <unistd.h>\n#include <cstdio>\nint main(){fclose(fopen("active","w"));sleep(4);}}, [""])
  end
end
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
until File.exist?("/var/local/lib/isolate/0/box/active") &&
      File.read("/sys/fs/cgroup/memory/box-0/tasks").strip != ""
  raise "live execution not observed" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
  sleep 0.02
end
Process.kill("KILL", child)
Process.wait(child)
raise if File.size("/run/r2p/slot").zero?
worker = fork do
  Process.groups = []
  Process::GID.change_privilege(1000)
  Process::UID.change_privilege(1000)
  R2p::Recovery.supervise do |identity|
    raise unless identity == File.read("/run/r2p/worker.id")
    raise unless R2p::Sandbox.available?
    raise unless Dir.glob("/run/r2p/attempt-*").empty?
    result = R2p::EvaluationRunner.new.evaluate("int main(){return 0;}", [""])
    raise unless result[:results].first[:status] == "executed" && R2p::Sandbox.clean?
  end
end
raise unless Process.wait2(worker).last.success?
puts "live interruption, automatic cleanup and fresh execution passed"
