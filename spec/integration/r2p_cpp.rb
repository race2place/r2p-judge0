require_relative "../../app/services/r2p/evaluation_runner"

class InvocationCounter
  def self.run
    calls = []
    trace = TracePoint.new(:call) do |event|
      next unless event.defined_class == R2p::Sandbox && event.method_id == :run
      calls << event.binding.local_variable_get(:command).first
    end
    result = trace.enable { yield }
    raise calls.inspect unless calls.count("/usr/local/gcc-9.2.0/bin/g++") == 1
    raise calls.inspect unless calls.count("./program") == result[:results].size
    raise "dirty sandbox" unless R2p::Sandbox.clean?
    puts "preparations=1 executions=#{result[:results].size}"
    result
  end
end

runner = R2p::EvaluationRunner.new
source = '#include <iostream>
int main(){ int x; std::cin >> x; std::cout << x * 2; }'
start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
run = InvocationCounter.run { runner.evaluate(source, %w[0 1 2 3 4]) }
puts "CPP total=#{Process.clock_gettime(Process::CLOCK_MONOTONIC)-start}"
raise run[:results].map { |r| r[:status] }.inspect unless run[:results].map { |r| Base64.decode64(r[:stdout_base64]) } == %w[0 2 4 6 8]
raise run[:results].map { |r| r[:status] }.inspect unless run[:results].all? { |r| r[:status] == "executed" }
mixed = <<~CPP
  #include <cstdio>
  #include <cstdlib>
  #include <unistd.h>
  int main() {
    static int count = 0;
    if (access("marker", F_OK) == 0) return 7;
    fclose(fopen("marker", "w"));
    int input;
    scanf("%d", &input);
    if (input == 1) for (;;) {}
    if (input == 2) abort();
    if (input == 3) sleep(10);
    if (input == 4) for (int i = 0; i < 70000; i++) putchar('a');
    printf("%d:%d", ++count, input);
  }
CPP
run = InvocationCounter.run { runner.evaluate(mixed, %w[0 1 2 3 4 5]) }
expected = %w[executed time_limit_exceeded runtime_error time_limit_exceeded output_limit_exceeded executed]
raise run[:results].map { |r| r[:status] }.inspect unless run[:results].map { |r| r[:status] } == expected
raise unless Base64.decode64(run[:results].last[:stdout_base64]) == "1:5"
raise unless Base64.decode64(run[:results][4][:stdout_base64]).size == 65536
invalid = InvocationCounter.run { runner.evaluate("invalid source", [""]) }
raise unless invalid[:compilation][:status] == "runtime_error" && invalid[:results].empty?
puts "C++ integration passed"
