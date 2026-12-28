require "base64"
require "zlib"
require_relative "languages"

module R2p
  # Strict, flat ZIP subset. Never extract to a host path. The central directory
  # and local headers must agree, and every byte must belong to an approved entry.
  class Archive
    class Invalid < StandardError; end
    class TooLarge < Invalid; end
    EXTENSIONS = {54 => %w[cpp h hpp], 62 => %w[java], 63 => %w[js], 71 => %w[py]}.freeze
    MAX_BYTES = 1024 * 1024
    MAX_ENTRY = 512 * 1024
    MAX_TOTAL = 8 * 1024 * 1024

    def initialize(bytes, language)
      @bytes = bytes.b
      @language = language
      @files = {}
      @names = {}
      @total = 0
    end

    def files
      raise TooLarge if @bytes.size > MAX_BYTES
      raise Invalid if @bytes.size < 22
      signature, disk, start, count, entries, size, offset, comment = @bytes[-22, 22].unpack("VvvvvVVv")
      raise Invalid unless signature == 0x06054b50 && disk.zero? && start.zero? && comment.zero?
      raise Invalid unless count == entries && count.between?(1, 100) && offset + size == @bytes.size - 22
      @cursor = offset
      @local = 0
      count.times { entry }
      raise Invalid unless @cursor == @bytes.size - 22 && @local == offset
      raise Invalid unless @files.key?(Languages::ENTRY.fetch(@language))
      @files
    rescue Zlib::Error
      raise Invalid
    end

    private

    def entry
      header = @bytes.byteslice(@cursor, 46)
      raise Invalid unless header&.size == 46
      signature, made, version, flags, method, time, date, crc, packed, size,
        length, extra, comment, disk, _, attributes, offset = header.unpack("VvvvvvvVVVvvvvvVV")
      raise Invalid unless signature == 0x02014b50 && [0, 3].include?(made >> 8)
      raise Invalid unless version <= 20 && [0, 2048].include?(flags) && [0, 8].include?(method)
      raise Invalid unless [extra, comment, disk].all?(&:zero?) && offset == @local
      mode = attributes >> 16
      raise Invalid unless [0, 0100000].include?(mode & 0170000) && (mode & 0111).zero? && (attributes & 16).zero?
      name = @bytes.byteslice(@cursor + 46, length)
      raise Invalid unless name&.match?(/\A[A-Za-z_][A-Za-z0-9_]{0,63}\.[a-z]{1,4}\z/)
      raise Invalid unless EXTENSIONS.fetch(@language).include?(name.split(".").last)
      raise Invalid if @names.key?(name.downcase) || name.match?(/\A(?:compile|run|runner|metadata)\./i)
      @names[name.downcase] = true
      @cursor += 46 + length
      expected = [0x04034b50, version, flags, method, time, date, crc, packed, size, length, 0].pack("VvvvvvVVVvv")
      raise Invalid unless @bytes.byteslice(offset, 30 + length) == expected + name
      @local += 30 + length
      payload = @bytes.byteslice(@local, packed)
      raise Invalid unless payload&.size == packed
      @local += packed
      raise TooLarge if size > MAX_ENTRY || @total + size > MAX_TOTAL
      data = method.zero? ? payload : inflate(payload)
      raise Invalid unless data.size == size && Zlib.crc32(data) == crc
      raise Invalid unless data.force_encoding("UTF-8").valid_encoding? && !data.include?("\0")
      @total += data.bytesize
      @files[name] = data
    end

    def inflate(payload)
      stream = Zlib::Inflate.new(-Zlib::MAX_WBITS)
      data = "".b
      offset = 0
      while offset < payload.size
        stream.inflate(payload.byteslice(offset, 4096)) do |chunk|
          raise TooLarge if data.size + chunk.size > MAX_ENTRY || @total + data.size + chunk.size > MAX_TOTAL
          data << chunk
        end
        offset += 4096
      end
      raise Invalid unless stream.finished? && stream.total_in == payload.size
      data
    ensure
      stream&.close
    end
  end
end
