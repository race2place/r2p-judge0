require_relative "../../app/services/r2p/sandbox"
require_relative "../../app/services/r2p/recovery"

sandbox = R2p::Sandbox
recovery = R2p::Recovery
slot = File.join(sandbox::PRIVATE, "slot")
File.write(slot, "unknown")
begin
  recovery.supervise { raise "unverified owner admitted" }
  raise "unexpected recovery"
rescue sandbox::Failure
  raise unless File.read(slot) == "unknown"
end

File.write(slot, "r2p-v1:#{'a' * 32}")
File.symlink("/tmp", File.join(sandbox::PRIVATE, "attempt-#{'a' * 32}"))
begin
  recovery.supervise { raise "symlink admitted" }
  raise "unexpected recovery"
rescue sandbox::Failure
  raise if File.size(slot).zero?
end
puts "rejected an unknown marker and symlinked attempt"
