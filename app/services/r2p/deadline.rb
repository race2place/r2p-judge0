module R2p
  class Deadline
    class Exceeded < StandardError; end

    def initialize(seconds, heartbeat: nil, interval: nil)
      @expires = monotonic + seconds
      @heartbeat = heartbeat
      @interval = interval
      @next_heartbeat = monotonic + interval if heartbeat
    end

    def remaining
      seconds = @expires - monotonic
      raise Exceeded unless seconds.positive?
      seconds
    end

    def check!
      remaining
      if @heartbeat && monotonic >= @next_heartbeat
        @heartbeat.call
        @next_heartbeat = monotonic + @interval
      end
      remaining
    end

    private

    def monotonic
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
