module R2p
  module Configuration
    def self.bound(name, fallback, range)
      value = Integer(ENV.fetch("R2P_#{name}", fallback.to_s), 10)
      raise ArgumentError, "Invalid R2P_#{name}" unless range.cover?(value)
      value
    end

    QUEUE_DEPTH = bound("QUEUE_DEPTH", 100, 1..1000)
    CLIENT_DEPTH = bound("CLIENT_DEPTH", 25, 1..QUEUE_DEPTH)
    RETENTION_HOURS = bound("RETENTION_HOURS", 24, 1..168)
    CASE_COUNT = bound("MAX_CASES", 50, 1..50)
    LEASE_SECONDS = bound("LEASE_SECONDS", 30, 10..120)
    CPU_MAX = bound("CPU_MAX_SECONDS", 15, 1..15)
    WALL_MAX = bound("WALL_MAX_SECONDS", 15, CPU_MAX..15)
    MEMORY_MAX = bound("MEMORY_MAX_KB", 512000, 131072..512000)
    JOB_SECONDS = bound("JOB_SECONDS", 600, 60..600)
  end
end
