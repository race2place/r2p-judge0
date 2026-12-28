require_relative "../../app/services/r2p/evaluation_runner"

runner = R2p::EvaluationRunner.new
source = "#include <iostream>\nint main(){ std::cout << 1; }"
# Deliberately constrain only this synthetic preparation.
box = R2p::Sandbox
limits = {cpu: 0.1, wall: 3, memory: 512000, processes: 32}
result = box.reserve do |sandbox|
  sandbox.execute(R2p::Languages.prepare(54, {"main.cpp" => source}),
    files: {"main.cpp" => source}, input: "", limits: limits)
end
raise unless result[:status] == "time_limit_exceeded" && box.clean?
puts "compiler timeout and cleanup passed"

# A failed export must leave the slot quarantined even when cleanup succeeds.
begin
  box.reserve do |sandbox|
    sandbox.execute(["/bin/true"], files: {}, input: "", limits: limits) do |path, _|
      R2p::Languages.export(54, path, {})
    end
  end
  raise "missing artifact unexpectedly accepted"
rescue Errno::ENOENT
  raise unless box.clean?
end
begin
  runner.evaluate(source, [""])
  raise "quarantined slot reused"
rescue box::Failure
  puts "missing artifact and quarantine passed"
end
