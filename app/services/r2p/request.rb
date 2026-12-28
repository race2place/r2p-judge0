require "json"
require "digest"
require_relative "../../../lib/r2p_body_limit"
require_relative "languages"
require_relative "archive"
require_relative "configuration"

module R2p
  class Request
    class Invalid < StandardError; end
    class TooLarge < Invalid; end
    MAX_BYTES = R2pBodyLimit::MAX_BYTES
    ID = /\A[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}\z/
    DEFAULTS = {"cpu_time_limit" => 2.0, "wall_time_limit" => 5.0, "memory_limit" => 256000}.freeze
    attr_reader :request_id, :language_id, :mode, :source, :limits, :cases, :fingerprint

    def initialize(raw)
      raise TooLarge if raw.bytesize > MAX_BYTES
      body = JSON.parse(raw, max_nesting: 8)
      keys!(body, %w[schema_version request_id mode language_id source_code source_archive limits test_cases])
      raise Invalid unless body["schema_version"].eql?(1)
      @request_id = body["request_id"]
      @language_id = body["language_id"]
      @mode = body["mode"]
      raise Invalid unless request_id.is_a?(String) && ID.match?(request_id) && %w[run submit custom].include?(mode)
      raise Invalid unless Languages::NAMES.key?(language_id)
      @source = source_bundle(body)
      @source = JSON.generate(@source.sort.to_h)
      @limits = validate_limits(body.fetch("limits", {}))
      @cases = validate_cases(body["test_cases"])
      raise Invalid if self.class.budget(language_id, cases.size, limits) > Configuration::JOB_SECONDS
      @fingerprint = Digest::SHA256.hexdigest(JSON.generate([1, language_id, mode, source, limits, cases]))
    rescue Archive::TooLarge
      raise TooLarge
    rescue JSON::ParserError, TypeError, Archive::Invalid, ArgumentError
      raise Invalid
    end

    def self.budget(language, count, limits)
      # Includes preparation, one sandbox per case and bounded control overhead.
      preparation = language == 62 ? 60 : 30
      preparation + (count + 1) * 5 + count * limits.fetch("wall_time_limit")
    end

    def self.defaults(language_id)
      values = case language_id
               when 62, 63 then DEFAULTS.merge("cpu_time_limit" => 5.0, "wall_time_limit" => 10.0, "memory_limit" => 512000)
               when 71 then DEFAULTS.merge("cpu_time_limit" => 4.0, "wall_time_limit" => 8.0)
               else DEFAULTS
               end
      values.merge("cpu_time_limit" => [values["cpu_time_limit"], Configuration::CPU_MAX].min,
        "wall_time_limit" => [values["wall_time_limit"], Configuration::WALL_MAX].min,
        "memory_limit" => [values["memory_limit"], Configuration::MEMORY_MAX].min)
    end

    private

    def source_bundle(body)
      raise Invalid unless body.key?("source_code") ^ body.key?("source_archive")
      if body.key?("source_code")
        code = body["source_code"]
        raise Invalid unless code.is_a?(String) && !code.empty? && code.valid_encoding?
        raise TooLarge if code.bytesize > 262144
        return {Languages::ENTRY.fetch(language_id) => code}
      end
      archive = body["source_archive"]
      keys!(archive, %w[format content_base64])
      content = archive["content_base64"]
      raise Invalid unless archive["format"] == "zip" && content.is_a?(String)
      raise TooLarge if content.bytesize > 4 * ((Archive::MAX_BYTES + 2) / 3)
      Archive.new(Base64.strict_decode64(content), language_id).files
    end

    def keys!(object, allowed)
      raise Invalid unless object.is_a?(Hash) && (object.keys - allowed).empty?
    end

    def validate_limits(values)
      keys!(values, DEFAULTS.keys)
      limits = self.class.defaults(language_id).merge(values)
      cpu, wall, memory = limits.values_at(*DEFAULTS.keys)
      raise Invalid unless [cpu, wall].all? { |v| v.is_a?(Numeric) && v.finite? }
      raise Invalid unless cpu.between?(0.1, Configuration::CPU_MAX) && wall <= Configuration::WALL_MAX
      raise Invalid unless wall >= [cpu, 1].max && memory.is_a?(Integer) && memory.between?(16384, Configuration::MEMORY_MAX)
      raise Invalid if [62, 63].include?(language_id) && memory < 131072
      limits.merge("cpu_time_limit" => cpu.to_f, "wall_time_limit" => wall.to_f)
    end

    def validate_cases(values)
      raise Invalid unless values.is_a?(Array) && values.size.between?(1, Configuration::CASE_COUNT)
      ids = {}
      cases = values.map do |item|
        keys!(item, %w[id stdin])
        id, input = item.values_at("id", "stdin")
        raise Invalid unless id.is_a?(String) && ID.match?(id) && !ids.key?(id) && input.is_a?(String) && input.valid_encoding?
        raise TooLarge if input.bytesize > 262144
        ids[id] = true
        [id, input]
      end
      raise TooLarge if cases.sum { |_, input| input.bytesize } > 2097152
      cases
    end
  end
end
