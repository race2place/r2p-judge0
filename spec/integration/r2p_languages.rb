require_relative "../../app/services/r2p/evaluation_runner"

sources = {
  62 => 'import java.util.*; class Main { static int n; public static void main(String[] args) { System.out.print(++n + ":" + new Scanner(System.in).nextInt()); } }',
  71 => "n = 0\nprint(str(n+1) + ':' + input(), end='')",
  63 => "let n = 0; process.stdout.write(++n + ':' + require('fs').readFileSync(0, 'utf8'))"
}
runner = R2p::EvaluationRunner.new
sources.each do |id, source|
  calls = []
  trace = TracePoint.new(:call) do |event|
    calls << event.binding.local_variable_get(:command) if event.defined_class == R2p::Sandbox && event.method_id == :run
  end
  policy = {cpu: 10, wall: 15, memory: 512000, processes: 64}
  result = trace.enable { runner.evaluate(source, %w[3 5], language_id: id, limits: policy) }
  puts result[:compilation].slice(:status, :cpu_time_seconds, :wall_time_seconds).inspect
  puts "language=#{id} invocations=#{calls.size} compilation=#{result[:compilation][:status]}"
  unless result[:results].map { |r| Base64.decode64(r[:stdout_base64]) } == %w[1:3 1:5]
    puts Base64.decode64(result[:compilation][:stderr_base64]).byteslice(0, 400)
    result[:results].each { |r| puts [r[:status], Base64.decode64(r[:stderr_base64]).byteslice(0, 400)].inspect }
    raise "wrong output"
  end
  raise unless calls.size == 3 && result[:results].all? { |r| r[:status] == "executed" }
  invalid = runner.evaluate("invalid !!!", [""], language_id: id, limits: policy)
  raise unless invalid[:results].empty? && invalid[:compilation][:status] == "runtime_error"
end
