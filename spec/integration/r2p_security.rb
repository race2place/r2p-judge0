require_relative "../../app/services/r2p/evaluation_runner"

program = <<~CPP
  #include <cstdio>
  #include <cstdlib>
  #include <unistd.h>
  #include <sys/socket.h>
  #include <arpa/inet.h>
  #include <sys/wait.h>
  #include <cstring>
  int main() {
    int c = getchar();
    if (c == 'm') {
      volatile char *memory = new char[128 * 1024 * 1024];
      for (int i = 0; i < 128 * 1024 * 1024; i += 4096) memory[i] = 1;
    }
    if (c == 'n') {
      sockaddr_in addr = {};
      addr.sin_family = AF_INET;
      addr.sin_port = htons(1);
      inet_pton(AF_INET, "192.0.2.1", &addr.sin_addr);
      int fd = socket(AF_INET, SOCK_STREAM, 0);
      if (fd >= 0 && connect(fd, (sockaddr*)&addr, sizeof(addr)) == 0) return 3;
      if (access("/run/r2p", F_OK) == 0 || access("/api", F_OK) == 0) return 4;
      if (access("/dev/vda", F_OK) == 0 || access("/dev/kmsg", F_OK) == 0) return 5;
      if (access("/dev/null", F_OK) != 0) return 6;
      puts("isolated");
    }
    if (c == 'b') {
      putchar(255);
      fprintf(stderr, "status:TO");
    }
    if (c == 'f') {
      if (fork() == 0) { sleep(30); _exit(0); }
      puts("parent");
    }
    if (c == 'e') {
      for (int i = 0; i < 70000; ++i) fputc('x', stderr);
    }
    if (c == 't') puts("status:TO");
    if (c == 's') {
      while ((c = getchar()) != EOF) putchar(c);
    }
  }
CPP
runner = R2p::EvaluationRunner.new
results = runner.evaluate(program, ["m", "n", "b", "f", "e", "t", "sπ\n\n", "s", ""],
  limits: {cpu: 2, wall: 5, processes: 16, memory: 32768})[:results]
puts results.map { |r| r[:status] }.inspect
raise unless results[0][:status] == "memory_limit_exceeded"
raise unless results[4][:status] == "output_limit_exceeded"
raise unless results[1..3].all? { |r| r[:status] == "executed" }
raise unless results[5..].all? { |r| r[:status] == "executed" }
raise unless Base64.decode64(results[2][:stdout_base64]) == "\xff".b
raise unless Base64.decode64(results[6][:stdout_base64]) == "π\n\n".b
raise unless results[7][:stdout_base64].empty? && results[8][:stdout_base64].empty?
raise unless R2p::Sandbox.clean? && Dir.children("/run/r2p") == ["slot"]
puts "sandbox security fixtures passed"
