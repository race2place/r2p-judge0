require_relative "sandbox"
require_relative "configuration"
require_relative "languages"

module R2p
  class EvaluationRunner
    PREPARE = {cpu: 15, wall: 30, memory: 512000, processes: 32}.freeze
    JAVA_PREPARE = PREPARE.merge(cpu: 45, wall: 60, processes: 64).freeze
    RUN = {cpu: 2, wall: 5, memory: 256000, processes: 16}.freeze

    def evaluate(source, inputs, limits: RUN, language_id: 54, deadline: nil)
      files = source.is_a?(String) ? {Languages::ENTRY.fetch(language_id) => source} : source
      raise ArgumentError unless files.is_a?(Hash) && files.key?(Languages::ENTRY.fetch(language_id))
      raise ArgumentError unless files.all? do |name, data|
        name.match?(/\A[A-Za-z_][A-Za-z0-9_]{0,63}\.[a-z]{1,4}\z/) && data.is_a?(String)
      end
      raise ArgumentError unless inputs.is_a?(Array) && inputs.size.between?(1, Configuration::CASE_COUNT)
      raise ArgumentError unless inputs.all? { |s| s.is_a?(String) && s.bytesize <= 262144 }
      raise ArgumentError if inputs.sum(&:bytesize) > 2097152
      Sandbox.reserve(deadline: deadline) do |box|
        artifact = nil
        preparation = language_id == 62 ? JAVA_PREPARE : PREPARE
        command = Languages.prepare(language_id, files)
        compilation = box.execute(command, files: files, input: "", limits: preparation) do |dir, result|
          next unless result[:status] == "executed"
          artifact = Languages.export(language_id, dir, files)
        end
        next {compilation: compilation, results: []} unless artifact
        command = Languages.runtime(language_id, limits.fetch(:memory))
        results = inputs.each_with_index.map do |input, position|
          result = box.execute(command, files: artifact, input: input, limits: limits)
          break if block_given? && yield(position, result) == :stop
          result
        end
        {compilation: compilation, results: results}
      end
    end
  end
end
