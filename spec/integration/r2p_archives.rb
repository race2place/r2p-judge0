require_relative "../../app/services/r2p/evaluation_runner"
require_relative "../../app/services/r2p/archive"

[54, 62, 71, 63].each do |id|
  files = R2p::Archive.new(File.binread("spec/fixtures/r2p/#{id}.zip"), id).files
  result = R2p::EvaluationRunner.new.evaluate(files, ["", ""], language_id: id,
    limits: {cpu: 10, wall: 15, memory: 512000, processes: 64})
  puts "ZIP language=#{id} preparation=#{result[:compilation][:status]} runs=#{result[:results].size}"
  raise unless result[:results].map { |item| Base64.decode64(item[:stdout_base64]) } == %w[42 42]
  raise unless R2p::Sandbox.clean?
end
