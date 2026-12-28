require "securerandom"
require "fileutils"

module R2p
  # The private directory belongs to exactly one worker installation.
  # Never run this against a legacy hierarchy or a shared filesystem.
  class Recovery
    def self.supervise
      Sandbox.check_environment!
      File.open("#{Sandbox::PRIVATE}/worker.lock", File::RDWR | File::CREAT | File::NOFOLLOW, 0600) do |lock|
        acquire!(lock)
        identity = worker_identity
        recover_slot!
        yield identity
      end
    end

    def self.acquire!(lock)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 70
      until lock.flock(File::LOCK_EX | File::LOCK_NB)
        raise Sandbox::Failure if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        sleep 0.1
      end
    end

    def self.worker_identity
      path = "#{Sandbox::PRIVATE}/worker.id"
      unless File.exist?(path)
        File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0600) do |file|
          file.write(SecureRandom.hex(16))
          file.fsync
        end
      end
      id = File.binread(path, 33)
      raise Sandbox::Failure unless id&.match?(/\A[0-9a-f]{32}\z/)
      id
    end

    def self.recover_slot!
      Sandbox.check_environment!
      File.open("#{Sandbox::PRIVATE}/slot", File::RDWR | File::CREAT | File::NOFOLLOW, 0600) do |slot|
        acquire!(slot)
        return if slot.size.zero? && Sandbox.clean?
        marker = slot.read(64)
        raise Sandbox::Failure unless marker.match?(/\Ar2p-v1:([0-9a-f]{32})\z/)
        directory = "#{Sandbox::PRIVATE}/attempt-#{marker.split(':').last}"
        raise Sandbox::Failure if File.symlink?(directory)
        Sandbox.controllers.each do |path|
          next unless File.directory?(path)
          raise Sandbox::Failure unless File.read("#{path}/tasks", 1).to_s.empty?
        end
        if File.directory?("#{Sandbox::BOX}/box")
          raise Sandbox::Failure if File.symlink?(Sandbox::BOX) || File.symlink?("#{Sandbox::BOX}/box")
          Sandbox.new(Sandbox::PRIVATE, slot: slot).cleanup!
        end
        raise Sandbox::Failure unless Sandbox.clean?
        FileUtils.remove_entry_secure(directory) if File.exist?(directory)
        slot.truncate(0)
        slot.fsync
      end
    end
  end
end
