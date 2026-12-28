module R2p
  class Supervisor
    def self.run
      stopping = false
      %w[TERM INT].each { |signal| Signal.trap(signal) { stopping = true } }
      Recovery.supervise do |identity|
        Evaluation.resume_owned!(identity)
        until stopping
          Evaluation.recover!
          mark_ready
          break if stopping
          sleep 0.5 unless Worker.process_one(worker_id: identity)
        end
      end
    ensure
      File.unlink(heartbeat_path) if File.exist?(heartbeat_path) && File.read(heartbeat_path) == Process.pid.to_s
    end

    def self.heartbeat_path
      "#{Sandbox::PRIVATE}/heartbeat"
    end

    def self.mark_ready
      File.open(heartbeat_path, File::WRONLY | File::CREAT | File::NOFOLLOW | File::TRUNC, 0600) do |file|
        file.write(Process.pid)
      end
    end
  end
end
