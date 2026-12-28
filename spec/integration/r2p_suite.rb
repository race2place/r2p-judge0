require_relative "../../app/services/r2p/evaluation_runner"

source = <<~CPP
  #include <cstdio>
  #include <ctime>
  class Solution {
  public:
    int twice(int n) { return n * 2; }
  };
  int main() {
    int n;
    scanf("%d", &n);
    if (n == 5) for (;;) {}
    clock_t start = clock();
    while (clock() - start < CLOCKS_PER_SEC / 10) {}
    printf("%d", Solution().twice(n));
  }
CPP

inputs = (1..20).map(&:to_s)
runner = R2p::EvaluationRunner.new
calls = []
trace = TracePoint.new(:call) do |event|
  next unless event.defined_class == R2p::Sandbox && event.method_id == :run
  calls << event.binding.local_variable_get(:command).first
end
results = trace.enable do
  runner.evaluate(source, inputs, limits: {cpu: 1, wall: 3, memory: 128000, processes: 8})
end.fetch(:results)
raise unless calls.size == 21 && calls.count("./program") == 20
raise unless results[4][:status] == "time_limit_exceeded"
results.each_with_index do |item, index|
  next if index == 4
  raise unless item[:status] == "executed"
  raise unless Base64.decode64(item[:stdout_base64]) == ((index + 1) * 2).to_s
end
cpu = results.sum { |r| r[:cpu_time_seconds] }
raise unless cpu > 1 && R2p::Sandbox.clean?
puts "20 cases, one preparation, 19 executions succeeded, case 5 timed out, aggregate CPU=#{cpu}"
