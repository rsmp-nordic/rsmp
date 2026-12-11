require 'timeout'

module RSMP
  # Simple protocol wrapper for reading/writing RSMP framed messages.
  class Protocol
    class FrameError < ConnectionError; end
    class FrameTimeout < FrameError; end

    DEFAULT_MAX_PAYLOAD_BYTES = 16 * 1024 * 1024
    DEFAULT_FRAME_TIMEOUT = 30

    # The observer's #observe method receives direction, message type (nil if unidentifiable),
    # JSON payload bytes and framed bytes once per read or successful write.
    def initialize(stream, traffic_observer: nil, max_payload_bytes: DEFAULT_MAX_PAYLOAD_BYTES,
                   frame_timeout: DEFAULT_FRAME_TIMEOUT)
      unless max_payload_bytes.is_a?(Integer) && max_payload_bytes.positive?
        raise ArgumentError, 'max_payload_bytes must be a positive integer'
      end
      unless frame_timeout.is_a?(Numeric) && frame_timeout.finite? && frame_timeout.positive?
        raise ArgumentError, 'frame_timeout must be positive and finite'
      end

      @traffic_observer = traffic_observer
      @stream = stream
      @max_payload_bytes = max_payload_bytes
      @frame_timeout = frame_timeout
      @peeked = nil
    end

    def read_line
      if @peeked
        line = @peeked
        @peeked = nil
        line
      else
        read
      end
    end

    def peek_line
      @peeked ||= read
      @peeked
    end

    def write_lines(data)
      frame = data + RSMP::Proxy::WRAPPING_DELIMITER
      @stream.write(frame)
      result = @stream.flush
      observe(:sent, data, frame)
      result
    end

    protected

    def read
      delimiter = RSMP::Proxy::WRAPPING_DELIMITER
      frame = read_first_byte
      return unless frame

      unless frame == delimiter
        tail = Timeout.timeout(@frame_timeout, FrameTimeout, 'Timed out reading RSMP frame') do
          @stream.gets(delimiter, @max_payload_bytes)
        end
        frame << tail.b if tail
      end
      payload = frame.delete_suffix(delimiter).force_encoding(Encoding::UTF_8)
      raise FrameError, "RSMP payload exceeds #{@max_payload_bytes} bytes" if payload.bytesize > @max_payload_bytes
      raise FrameError, 'Connection closed before the RSMP frame delimiter' unless frame.end_with?(delimiter)

      observe(:received, payload, frame)
      payload
    end

    def read_first_byte
      @stream.readpartial(1).b
    rescue EOFError
      nil
    end

    def observe(direction, payload, frame)
      @traffic_observer&.observe(direction, message_type(payload), payload.bytesize, frame.bytesize)
    end

    def message_type(payload)
      attributes = JSON.parse(payload)
      type = attributes['type'] if attributes.is_a?(Hash)
      type if type.is_a?(String) && type.valid_encoding? && !type.empty?
    rescue JSON::ParserError
      nil
    end
  end
end
