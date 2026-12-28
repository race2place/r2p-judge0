require "base64"
require "tmpdir"
require "timeout"
require "securerandom"
require "fileutils"
require_relative "deadline"

module R2p
  class Sandbox
    class Failure < StandardError; end
    class Watchdog < Failure; end

    ROOT = "/var/local/lib/isolate"
    CG_ROOT = ENV["R2P_NATIVE_WORKER"] == "1" ? "/r2p-cgroup" : "/sys/fs/cgroup"
    PRIVATE = "/run/r2p"
    BOX_ID = ENV.fetch("R2P_BOX_ID", "0")
    raise Failure unless BOX_ID.match?(/\A[0-5]\z/)
    BOX = "#{ROOT}/#{BOX_ID}"
    ISOLATE = ["/usr/local/bin/isolate", "--cg", "-b", BOX_ID].freeze
    DEVICES = "/run/r2p-dev"
    OUTPUT = 64 * 1024

    # Only a dedicated worker with an exclusive Isolate hierarchy may use this slot.
    def self.reserve(deadline: nil)
      check_environment!
      File.open("#{PRIVATE}/slot", File::RDWR | File::CREAT | File::NOFOLLOW, 0600) do |slot|
        raise Failure unless slot.flock(File::LOCK_EX | File::LOCK_NB)
        raise Failure unless slot.size.zero? && clean?
        nonce = SecureRandom.hex(16)
        slot.write("r2p-v1:#{nonce}")
        slot.flush
        slot.fsync
        directory = "#{PRIVATE}/attempt-#{nonce}"
        Dir.mkdir(directory, 0700)
        begin
          result = yield new(directory, slot: slot, deadline: deadline)
        ensure
          FileUtils.remove_entry_secure(directory)
        end
        raise Failure unless clean?
        slot.truncate(0)
        slot.fsync
        result
      end
    end

    def self.check_environment!
      raise Failure unless ENV["R2P_PRIVATE_WORKER"] == "1"
      private_dir = File.lstat(PRIVATE)
      raise Failure unless private_dir.directory? && private_dir.uid == Process.uid && private_dir.mode & 0777 == 0700
      mount = File.readlines("/proc/mounts").find { |line| line.split[1] == ROOT }
      raise Failure unless mount && mount.split[2] == "tmpfs"
      options = mount.split[3].split(",")
      raise Failure unless options.include?("size=65536k") && options.include?("nr_inodes=4096")
      raise Failure unless File.stat(DEVICES).uid.zero? && (File.stat(DEVICES).mode & 022).zero?
      raise Failure unless Dir.children(DEVICES).sort == %w[null random urandom zero]
      raise Failure unless File.file?("#{CG_ROOT}/memory/memory.limit_in_bytes")
      raise Failure unless File.file?("#{CG_ROOT}/cpuacct/cpuacct.usage")
    end

    def self.available?
      check_environment!
      File.open("#{PRIVATE}/slot", File::RDONLY | File::NOFOLLOW) do |slot|
        slot.flock(File::LOCK_EX | File::LOCK_NB) && slot.size.zero? && clean?
      end
    rescue SystemCallError, Failure
      false
    end

    def self.controllers
      %w[memory cpuacct cpuset].map { |name| "#{CG_ROOT}/#{name}/box-#{BOX_ID}" }
    end

    def self.clean?
      !File.exist?(BOX) && controllers.all? { |path| File.directory?(File.dirname(path)) && !File.exist?(path) }
    end

    def initialize(directory, slot:, deadline: nil)
      @directory = directory
      @slot = slot
      @deadline = deadline
    end

    def execute(command, files:, input:, limits:)
      @deadline&.check!
      raise Failure unless self.class.clean?
      path = control("--init")
      raise Failure unless path == BOX
      begin
        files.each do |name, data|
          raise Failure unless name.match?(/\A[A-Za-z0-9_$]+(?:\.[a-z]+)?\z/)
          File.binwrite("#{BOX}/box/#{name}", data)
          File.chmod(name == "program" ? 0555 : 0444, "#{BOX}/box/#{name}")
        end
        result = run(command, input, limits)
        yield "#{BOX}/box", result if block_given?
        result
      ensure
        cleanup!
      end
    end

    def cleanup!
      control("--cleanup")
      raise Failure unless self.class.clean?
    end

    private

    # A small trusted guardian keeps the reservation locked if Rails dies.
    # Isolate receives only standard streams, never the lock or DB descriptors.
    def spawn_guarded(args, streams)
      fork do
        Process.setpgrp
        pid = Process.spawn(*args, **streams, close_others: true)
        exit! Process.wait2(pid).last.exitstatus || 2
      end
    end

    def control(action)
      output = File.join(@directory, "control")
      pid = spawn_guarded(ISOLATE + [action], {in: File::NULL, out: output, err: File::NULL})
      raise Failure unless wait_for(pid, 5, check_job: action != "--cleanup").success?
      File.binread(output, 1024).to_s.strip
    end

    def wait_for(pid, seconds, check_job: true)
      cutoff = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
      loop do
        result = Process.wait2(pid, Process::WNOHANG)
        return result.last if result
        @deadline&.check! if check_job
        raise Watchdog if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= cutoff
        sleep 0.02
      end
    rescue StandardError
      begin
        Process.kill("TERM", -pid)
      rescue Errno::ESRCH
        # The process exited between the deadline and the signal.
      end
      begin
        Timeout.timeout(2, Watchdog) { Process.wait2(pid) }
      rescue Watchdog
        Process.kill("KILL", -pid)
        Process.detach(pid)
      end
      raise
    end

    def run(command, input, limits)
      meta = File.join(@directory, "meta")
      args = ISOLATE + %W[-s --cg-timing --cg-mem=#{limits.fetch(:memory)}
        -t #{limits.fetch(:cpu)} -w #{limits.fetch(:wall)} -x 0 -p#{limits.fetch(:processes)}
        -k 64000 -f 8192 -M #{meta} --dir=dev=#{DEVICES}:dev -E HOME=/tmp -E PATH=/usr/bin:/bin
        -E LD_LIBRARY_PATH=/usr/local/gcc-9.2.0/lib64 --run --] + command
      File.binwrite("#{@directory}/stdin", input)
      streams = Array.new(2) { IO.pipe }
      pid = spawn_guarded(args, {in: "#{@directory}/stdin", out: streams[0][1], err: streams[1][1]})
      streams.each { |_, writer| writer.close }
      readers = streams.map do |reader, _|
        Thread.new do
          data = "".b
          while (chunk = reader.read(8192))
            data << chunk.byteslice(0, OUTPUT + 1 - data.bytesize)
          end
          data
        end
      end
      status = wait_for(pid, limits.fetch(:wall) + 5)
      stdout, stderr = Timeout.timeout(2, Watchdog) { readers.map(&:value) }
      @deadline&.check!
      raise Failure unless [0, 1].include?(status.exitstatus)
      fields = File.readlines(meta, chomp: true).map { |line| line.split(":", 2) }.to_h
      File.unlink(meta)
      truncated = [stdout, stderr].any? { |bytes| bytes.size > OUTPUT }
      verdict = case fields["status"]
                when "TO" then "time_limit_exceeded"
                when "RE", "SG" then "runtime_error"
                when nil
                  raise Failure unless status.success? && fields["exitcode"] == "0"
                  "executed"
                else raise Failure
                end
      verdict = "output_limit_exceeded" if truncated
      verdict = "memory_limit_exceeded" if fields["cg-oom-killed"] == "1"
      {
        status: verdict, stdout_base64: Base64.strict_encode64(stdout.byteslice(0, OUTPUT)),
        stderr_base64: Base64.strict_encode64(stderr.byteslice(0, OUTPUT)),
        output_truncated: truncated, cpu_time_seconds: Float(fields.fetch("time")),
        wall_time_seconds: Float(fields.fetch("time-wall")), memory_kb: Integer(fields.fetch("cg-mem")),
        exit_code: fields["exitcode"]&.to_i, exit_signal: fields["exitsig"]&.to_i
      }
    ensure
      readers&.each(&:kill)
      streams&.flatten&.each(&:close)
    end
  end
end
